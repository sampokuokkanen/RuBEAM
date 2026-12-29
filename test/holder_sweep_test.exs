defmodule RuBEAM.HolderSweepTest do
  use ExUnit.Case, async: true
  alias RuBEAM.{Holder, Obj}

  defp obj(ivars), do: %Obj{class: "T", ivars: Holder.new(ivars)}
  defp there?(%Obj{ivars: iv}), do: Holder.known_state(iv) not in [nil, %{}]

  test "sweep forgets the holders nothing in the process refers to" do
    Task.async(fn ->
      inner = obj(%{a: 1})
      kept = obj(%{b: [{:hash, [{"k", inner}]}]})
      in_block = obj(%{c: 1})
      gone = obj(%{d: 1})
      # (two that refer to each other, and nothing to them)
      one = obj(%{e: 1})
      two = obj(%{e: one})
      Holder.put(one, :two, two)

      Process.put(:root, kept)
      Process.put(:block, fn -> in_block end)

      assert Holder.sweep() == 3
      assert Enum.map([kept, inner, in_block, gone, one, two], &there?/1) == [true, true, true, false, false, false]
      assert Holder.sweep() == 0
    end)
    |> Task.await()
  end
end
