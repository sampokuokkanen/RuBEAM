defmodule Corundum.FreshTest do
  use ExUnit.Case, async: true
  alias Corundum.Fresh

  # each name is an atom, kept for good: with the class in them, compiling a
  # Rails app came to 87% of the VM's limit
  test "classes share the names of local variables, not those of tags" do
    ids = fn unit, f -> Fresh.scoped(unit, fn -> [f.(), f.()] end) end
    assert ids.("A", &Fresh.local/0) == ids.("B", &Fresh.local/0)
    assert ids.("A", &Fresh.id/0) != ids.("B", &Fresh.id/0)
  end

  test "a name made outside any class isn't one made inside" do
    Fresh.reset()
    outside = Fresh.local()
    refute outside in Fresh.scoped("A", fn -> for(_ <- 1..5, do: Fresh.local()) end)
  end
end
