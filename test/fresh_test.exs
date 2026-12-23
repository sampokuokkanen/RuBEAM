defmodule Corundum.FreshTest do
  use ExUnit.Case, async: true
  alias Corundum.Fresh

  # each name is an atom, kept for good: with the class in them, compiling a
  # Rails app came to 87% of the VM's limit
  test "methods share the names of local variables; tags are each class's own" do
    ids = fn unit, f -> Fresh.scoped(unit, fn -> Fresh.in_method(fn -> [f.(), f.()] end) end) end
    assert ids.("A", &Fresh.local/0) == [0, 1]
    assert ids.("B", &Fresh.local/0) == [0, 1]
    assert ids.("A", &Fresh.id/0) != ids.("B", &Fresh.id/0)
  end

  test "a name made outside a method isn't one made inside" do
    Fresh.reset()
    inside = fn -> Fresh.in_method(fn -> for(_ <- 1..5, do: Fresh.local()) end) end
    refute Fresh.local() in inside.()
    Fresh.scoped("A", fn -> refute(Fresh.local() in inside.()) end)
  end

  test "a method inside another goes on with its numbers" do
    assert [0, 1, 2] == Fresh.in_method(fn -> [Fresh.local(), Fresh.in_method(&Fresh.local/0), Fresh.local()] end)
  end

  test "a hidden local has one name in its method" do
    assert ["__h0", "__h1", "__h0"] == Fresh.in_method(fn -> Enum.map(~w(__arg7 __op9 __arg7), &Fresh.hidden/1) end)
  end
end
