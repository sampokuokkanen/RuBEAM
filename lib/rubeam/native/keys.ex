defmodule RuBEAM.Native.Keys do
  @moduledoc """
  Hash#symbolize_keys and stringify_keys (shims/patches/active_support/core_ext/hash/keys.after.rb): the Hash itself
  where its keys are what's asked for. `:__rubeam_undef__`: one that this doesn't know, which Rails' method takes.
  """
  @other :__rubeam_undef__

  def symbols({:hash, pairs} = h) do
    if texts?(pairs), do: {:hash, as_symbols(pairs)}, else: all(h, pairs, &symbol/1)
  end

  def symbols({:mhash, m, rev} = h) when is_list(rev), do: large(h, m, rev, &symbol/1)
  def symbols(_), do: @other

  def strings({:hash, pairs} = h) do
    if symbols?(pairs), do: {:hash, as_strings(pairs)}, else: all(h, pairs, &string/1)
  end

  def strings({:mhash, m, rev} = h) when is_list(rev), do: large(h, m, rev, &string/1)
  def strings(_), do: @other

  @doc "the values of `keys`, all texts, nil where there's none (a request's settings, at one go)"
  def values({:hash, pairs}, keys), do: for(k <- keys, do: with({_, v} <- :lists.keyfind(k, 1, pairs), do: v, else: (_ -> nil)))
  def values({:mhash, m, _}, keys), do: for(k <- keys, do: Map.get(m, k))
  def values({:dhash, h, _}, keys), do: values(h, keys)

  @doc "an ASCII text in lower case (Rack::Headers' names); nil for anything else"
  def lower(k) when is_binary(k) do
    case lower?(k) do
      true -> k
      false -> String.downcase(k, :ascii)
      nil -> nil
    end
  end

  def lower(_), do: nil

  defp lower?(<<c, rest::binary>>) when c in ?A..?Z, do: if(ascii?(rest), do: false)
  defp lower?(<<c, rest::binary>>) when c < 128, do: lower?(rest)
  defp lower?(<<>>), do: true
  defp lower?(_), do: nil

  # (mostly they're all of one kind: then no two become one)
  defp texts?([{k, _} | rest]), do: is_binary(k) and ascii?(k) and (rest == [] or texts?(rest))
  defp texts?([]), do: false
  defp as_symbols([{k, v} | rest]), do: [{{:sym, k}, v} | as_symbols(rest)]
  defp as_symbols([]), do: []
  defp symbols?([{{:sym, s}, _} | rest]) when is_binary(s), do: rest == [] or symbols?(rest)
  defp symbols?(_), do: false
  defp as_strings([{{:sym, s}, v} | rest]), do: [{s, v} | as_strings(rest)]
  defp as_strings([]), do: []

  defp ascii?(<<c, rest::binary>>), do: c < 128 and ascii?(rest)
  defp ascii?(<<>>), do: true

  defp symbol({:sym, _} = k), do: k
  # (`to_sym` raises, and the key stays)
  defp symbol(k) when is_binary(k), do: if(String.valid?(k), do: {:sym, k}, else: @other)
  defp symbol(k) when is_number(k) or is_atom(k), do: k
  defp symbol(_), do: @other

  defp string(k) when is_binary(k), do: k
  defp string({:sym, s}) when is_binary(s), do: s
  defp string(_), do: @other

  defp all(h, pairs, key) do
    case keyed(pairs, key, pairs) do
      :same -> h
      @other -> @other
      keyed -> {:hash, keyed}
    end
  end

  # the pairs; :same, where none changes, so that nothing is made
  defp keyed([], _, _), do: :same

  defp keyed([{k, v} | rest], key, all) do
    new = key.(k)

    case new != @other and keyed(rest, key, all) do
      false -> @other
      @other -> @other
      :same when new === k -> :same
      :same -> put(new, k, v, rest, all)
      keyed -> put(new, k, v, keyed, all)
    end
  end

  # (`{a: 1, "a" => 2}`: two keys become one)
  defp put(new, k, v, rest, all), do: if(new !== k and :lists.keymember(new, 1, all), do: @other, else: [{new, v} | rest])

  defp large(h, m, rev, key) do
    keys = Enum.map(rev, key)

    cond do
      keys === rev -> h
      @other in keys -> @other
      true ->
        new = :maps.from_list(Enum.zip_with(keys, rev, fn k, old -> {k, :erlang.map_get(old, m)} end))
        if map_size(new) == map_size(m), do: {:mhash, new, keys}, else: @other
    end
  end
end
