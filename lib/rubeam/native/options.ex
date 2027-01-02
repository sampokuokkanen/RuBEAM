defmodule RuBEAM.Native.Options do
  @moduledoc "ActiveSupport::OrderedOptions: a setting read from the object itself (shims/patches/active_support/ordered_options.after.rb)"
  alias RuBEAM.Obj

  @doc "[the value] of a key that the Hash itself has, without its default; or nil"
  def own(%Obj{ivars: %{__value__: value}}, key) do
    case value do
      {tag, pairs, _} when tag == :dhash and is_list(pairs) -> own_pair(pairs, key)
      {:hash, pairs} -> own_pair(pairs, key)
      {:mhash, %{^key => v}, _} -> [v]
      {:dhash, {:mhash, %{^key => v}, _}, _} -> [v]
      _ -> nil
    end
  end

  def own(_, _), do: nil

  defp own_pair(pairs, key), do: with({_, v} <- List.keyfind(pairs, key, 0), do: [v], else: (_ -> nil))
end
