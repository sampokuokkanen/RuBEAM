defmodule Corundum.Native.I18nFallbacks do
  @moduledoc """
  I18n::Locale::Fallbacks (shims/patches/i18n/locale/fallbacks.rb). The gem
  keeps its mappings in the object and caches what it computes in itself (it
  is a Hash), and `I18n.fallbacks.map(ca: :"es-ES")` changes the object
  `I18n.fallbacks` returns. Under value semantics both changes went to a copy:
  the mapping was lost, and every lookup computed again.

  Here a Fallbacks object holds an id, and its mappings and defaults live in
  persistent_term under that id: every copy, in every process, sees a change,
  as in Ruby. They're written when fallbacks are configured (boot); each write
  makes the VM scan every process. A lookup computes the chain from them, as
  the gem's `compute` does with Tag::Simple (the default tag implementation;
  the shim keeps Ruby's compute for any other), and keeps it, as the gem does.
  """

  defp key(id), do: {__MODULE__, id}
  # (map: [{from, [to, ...]}], in the order mapped, as the gem's Hash)
  defp state(id), do: :persistent_term.get(key(id), %{map: [], defaults: [], cache: %{}})
  defp put(id, st), do: (:persistent_term.put(key(id), st); nil)

  @doc "a new, empty table's id"
  def new, do: (id = :erlang.unique_integer([:positive]); put(id, %{map: [], defaults: [], cache: %{}}); id)

  @doc "`map(from => to)`: to's locales appended to from's mappings"
  def map(id, {:sym, _} = from, to) when is_list(to) do
    st = state(id)
    map =
      case List.keyfind(st.map, from, 0) do
        {_, old} -> List.keyreplace(st.map, from, 0, {from, old ++ to})
        nil -> st.map ++ [{from, to}]
      end

    put(id, %{st | map: map})
  end

  def set_defaults(id, defaults) when is_list(defaults), do: put(id, %{state(id) | defaults: defaults})
  def defaults(id), do: state(id).defaults

  @doc "the mappings, as a Hash ({from: [to, ...]})"
  def mappings(id), do: {:hash, state(id).map}

  @doc "the locales mapped from `from`, or nil"
  def mapped(id, from), do: (case List.keyfind(state(id).map, from, 0) do {_, to} -> to; nil -> nil end)

  def empty?(id), do: (st = state(id); st.map == [] and st.defaults == [])

  @doc "the fallbacks of `locale` (Tag::Simple's parents), as Fallbacks#compute"
  # (kept once computed, as the gem stores it in itself: a later `map` doesn't
  # change a locale already looked up, in Ruby either; one write per locale)
  def get(id, {:sym, _} = locale) do
    st = state(id)

    case st.cache do
      %{^locale => found} ->
        found

      _ ->
        found = compute([locale], st, true, [])
        put(id, %{st | cache: Map.put(st.cache, locale, found)})
        found
    end
  end

  @doc "a locale's kept fallbacks, or nil; and keeping them (for a tag implementation computed in Ruby)"
  def cached(id, locale), do: Map.get(state(id).cache, locale)
  def keep(id, locale, found), do: (st = state(id); put(id, %{st | cache: Map.put(st.cache, locale, found)}); found)

  defp compute(tags, st, defaults?, exclude) do
    result =
      Enum.reduce(tags, [], fn tag, result ->
        own = self_and_parents(tag) -- exclude
        result = result ++ own

        Enum.reduce(own, result, fn t, result ->
          case List.keyfind(st.map, t, 0) do
            {_, to} -> result ++ compute(to, st, false, exclude ++ result)
            nil -> result
          end
        end)
      end)

    result = if defaults?, do: result ++ st.defaults, else: result
    result |> Enum.uniq() |> Enum.reject(&is_nil/1)
  end

  # Tag::Simple: "de-AT-x" -> de-AT-x, de-AT, de (split as Ruby's split, which drops trailing empties)
  defp self_and_parents({:sym, s}) do
    segs = s |> String.split("-") |> Enum.reverse() |> Enum.drop_while(&(&1 == "")) |> Enum.reverse()
    [{:sym, s} | for(n <- (length(segs) - 1)..1//-1, n >= 1, do: {:sym, segs |> Enum.take(n) |> Enum.join("-")})]
  end
end
