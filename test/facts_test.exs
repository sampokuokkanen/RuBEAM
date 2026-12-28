defmodule RuBEAM.FactsTest do
  use ExUnit.Case, async: false
  alias RuBEAM.Native.{Facts, Notify}

  @missing {:sym, "__missing__"}

  setup do
    {:ok, c: {:class, "FactsTest#{System.unique_integer([:positive])}"}}
  end

  defp elsewhere(f), do: Task.await(Task.async(f))

  test "kept for every process until a setting changes", %{c: c} do
    assert Facts.get(:t, c) == @missing
    assert Facts.keep(:t, c, [1]) == [1]
    assert Facts.get(:t, c) == [1]
    assert elsewhere(fn -> Facts.get(:t, c) end) == [1]
    assert Facts.get(:other, c) == @missing

    Notify.bump()
    assert Facts.get(:t, c) == @missing
    assert elsewhere(fn -> Facts.get(:t, c) end) == @missing
  end

  test "until a method is defined", %{c: c} do
    Facts.get(:t, c)
    Facts.keep(:t, c, [1])
    RuBEAM.MethodCache.changed()
    assert Facts.get(:t, c) == @missing
  end

  test "stale facts are replaced once a second at most: until then each process has its own", %{c: c} do
    Facts.get(:t, c)
    Facts.keep(:t, c, [1])
    Notify.bump()
    Facts.get(:t, c)
    assert Facts.keep(:t, c, [2]) == [2]
    assert Facts.get(:t, c) == [2]
    assert elsewhere(fn -> Facts.get(:t, c) end) == @missing

    Process.sleep(1010)

    elsewhere(fn ->
      Facts.get(:t, c)
      Facts.keep(:t, c, [3])
    end)

    assert elsewhere(fn -> Facts.get(:t, c) end) == [3]
  end

  test "not kept when a setting changed while they were worked out", %{c: c} do
    Facts.get(:t, c)
    Notify.bump()
    assert Facts.keep(:t, c, [1]) == [1]
    assert Facts.get(:t, c) == @missing
  end

  test "working them out may ask for them", %{c: c} do
    assert Facts.get(:t, c) == @missing
    assert Facts.get(:t, c) == @missing
    assert Facts.keep(:t, c, [1]) == [1]
    assert Facts.keep(:t, c, [1]) == [1]
    assert Facts.get(:t, c) == [1]
  end
end
