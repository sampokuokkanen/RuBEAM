defmodule RuBEAM.Native.Params do
  @moduledoc """
  A request's path and parameters, in one pass each: whether the path is as it should be,
  the parameters of a request that has only its path's, and the ones that go to the log,
  filtered (`shims/patches/action_dispatch/http/request.after.rb`,
  `active_support/parameter_filter.after.rb`).

  Each knows the plain cases, and answers :__missing__ (or nil) for any other, which is
  Rails' to work out.
  """
  alias RuBEAM.{Obj, Regexp, Values}

  @missing {:sym, "__missing__"}
  @matched ~w(action_dispatch.request.parameters action_dispatch.request.path_parameters action_dispatch.request.controller_class action_dispatch.route)
  @hwia "ActiveSupport::HashWithIndifferentAccess"

  # --- Journey::Router::Utils.normalized_path? ---------------------------------
  @doc "whether an ASCII path is normalized already; nil: ask Rails"
  def normalized("/"), do: true
  def normalized("/" <> path), do: normalized(path, ?/)
  def normalized(_), do: nil

  defp normalized(<<?/, _::binary>>, ?/), do: false
  defp normalized(<<?%, _::binary>>, _), do: false
  defp normalized(<<c, rest::binary>>, _) when c < 128, do: normalized(rest, c)
  defp normalized(<<>>, last), do: last != ?/
  defp normalized(_, _), do: nil

  # --- Request#path_parameters= ------------------------------------------------
  @doc """
  `env` with a request's path parameters, controller and route (nil: none), written at once;
  nil when it has some of an earlier match, or a parameter read by then
  """
  def matched({:hash, pairs}, params, class, route) do
    if not matched?(pairs), do: Values.mh({:hash, pairs ++ matches(params, class, route)})
  end

  def matched({:mhash, m, rev} = h, params, class, route) when is_list(rev) do
    if not Enum.any?(@matched, &is_map_key(m, &1)),
      do: Enum.reduce(matches(params, class, route), h, fn {k, v}, h -> Values.mh_put(h, k, v) end)
  end

  def matched(_, _, _, _), do: nil

  defp matches(params, class, route) do
    route = if route == nil, do: [], else: [{"action_dispatch.route", route}]
    [{"action_dispatch.request.path_parameters", params}, {"action_dispatch.request.controller_class", class} | route]
  end

  defp matched?([{"action_dispatch.r" <> _ = k, _} | _]) when k in @matched, do: true
  defp matched?([_ | rest]), do: matched?(rest)
  defp matched?([]), do: false

  # --- Request#formats, #__vary -------------------------------------------------
  @doc """
  Whether a request whose parameters were read names no format in them and isn't from
  XMLHttpRequest: the formats it takes are its Accept's and its path's to say.
  """
  def unnamed_format({t, _} = env) when t == :hash, do: unnamed_format_in(env)
  def unnamed_format({:mhash, _, _} = env), do: unnamed_format_in(env)
  def unnamed_format(_), do: false

  defp unnamed_format_in(env) do
    with %Obj{class: @hwia, ivars: %{__value__: params}} <- at(env, "action_dispatch.request.parameters") do
      at(params, "format") in [nil, false] and at(env, "HTTP_X_REQUESTED_WITH") in [nil, false]
    else
      _ -> false
    end
  end

  @doc "for such a request: the Accept to look at (nil: there's none), or false when its path may name a format"
  def accept(env) do
    path = at(env, "action_dispatch.original_path") || at(env, "PATH_INFO")

    if is_binary(path) and :binary.match(path, ".") == :nomatch do
      case at(env, "HTTP_ACCEPT") do
        "" -> nil
        accept -> accept
      end
    else
      false
    end
  end

  @doc "a header of `env`, or nil"
  def at({:hash, pairs}, k) do
    case :lists.keyfind(k, 1, pairs) do
      {_, v} -> v
      false -> nil
    end
  end

  def at({:mhash, m, _}, k), do: Map.get(m, k)
  def at(_, _), do: nil

  # --- HashWithIndifferentAccess -----------------------------------------------
  @doc "`empty` (a new HashWithIndifferentAccess) with the pairs of a Hash of plain values"
  def indifferent(%Obj{class: @hwia, ivars: %{__value__: {:hash, []}} = iv} = empty, {:hash, pairs}) do
    case strings(pairs, []) do
      nil -> @missing
      pairs -> %{empty | ivars: %{iv | __value__: Values.mh({:hash, pairs})}}
    end
  end

  def indifferent(_, _), do: @missing

  defp strings([], acc), do: :lists.reverse(acc)
  defp strings([{{:sym, k}, v} | rest], acc), do: strings([{k, v} | rest], acc)

  # (`:id` and "id" are one key there)
  defp strings([{k, v} | rest], acc) when is_binary(k) and (is_binary(v) or is_number(v) or is_atom(v) or (is_tuple(v) and elem(v, 0) == :sym)),
    do: if(List.keymember?(acc, k, 0), do: nil, else: strings(rest, [{k, v} | acc]))

  defp strings(_, _), do: nil

  # --- ParameterFilter ---------------------------------------------------------
  @doc """
  A filter's regexps for `filter/4`: `[tree, others]`. Nearly all of them are words in any
  case (`:passw`, or the union `precompile_filters` makes of them), which become one tree
  of characters that a key is held against; `others` are matched as regexps.
  """
  def words(regexps) when is_list(regexps) do
    {words, others} =
      Enum.reduce(regexps, {[], []}, fn re, {words, others} ->
        case words_of(re) do
          nil -> {words, [re | others]}
          ws -> {ws ++ words, others}
        end
      end)

    [{:rubeam_words, Enum.reduce(words, %{}, &grow(&2, String.downcase(&1, :ascii)))}, Enum.reverse(others)]
  end

  defp words_of({:regex, src, "i"}), do: all_words(String.split(src, "|"), ~r/\A(\w+)\z/)
  defp words_of({:regex, src, ""}), do: all_words(String.split(src, "|"), ~r/\A\(\?i-mx:(\w+)\)\z/)
  defp words_of(_), do: nil

  defp all_words(parts, re) do
    found = Enum.map(parts, &Regex.run(re, &1, capture: :all_but_first))
    if Enum.all?(found), do: List.flatten(found)
  end

  # (a word that starts another is enough: `true` ends one)
  defp grow(true, _), do: true
  defp grow(_, <<>>), do: true
  defp grow(tree, <<c, rest::binary>>), do: Map.put(tree, c, grow(Map.get(tree, c, %{}), rest))

  @doc "the parameters with the values of the filtered keys replaced by `mask`"
  def filter(params, {:rubeam_words, tree}, others, mask) when is_binary(mask) and is_list(others) do
    hash(params, {tree, others, mask})
  catch
    :rails -> @missing
  end

  def filter(_, _, _, _), do: @missing

  defp hash(%Obj{class: @hwia, ivars: %{__value__: h} = iv} = o, f) when map_size(iv) == 1, do: %{o | ivars: %{__value__: pairs(h, f, true)}}
  defp hash({t, _} = h, f) when t == :hash, do: pairs(h, f, false)
  defp hash({:mhash, _, _} = h, f), do: pairs(h, f, false)
  defp hash(_, _), do: throw(:rails)

  defp pairs({:hash, l}, f, in?), do: {:hash, Enum.map(l, fn {k, v} -> {k, value(k, v, f, in?)} end)}
  defp pairs({:mhash, _, rev} = h, f, in?) when is_list(rev), do: Values.mh(pairs(Values.hn(h), f, in?))
  # (with a default: the copy has none)
  defp pairs(_, _, _), do: throw(:rails)

  defp value(k, v, {tree, others, mask} = f, in?), do: if(masked?(name(k), tree, others), do: mask, else: inner(v, f, in?))

  # in?: in a HashWithIndifferentAccess, where a Hash would become one
  defp inner(v, _, _) when is_binary(v) or is_number(v) or is_atom(v), do: v
  defp inner({:sym, _} = v, _, _), do: v
  # (the elements go by the key of the array, which isn't filtered)
  defp inner(l, f, in?) when is_list(l), do: Enum.map(l, &inner(&1, f, in?))
  defp inner({t, _} = h, f, false) when t == :hash, do: hash(h, f)
  defp inner({:mhash, _, _} = h, f, false), do: hash(h, f)
  defp inner(%Obj{class: @hwia} = o, f, _), do: hash(o, f)
  # (an uploaded file)
  defp inner(%Obj{ivars: iv} = o, _, _) when not is_map_key(iv, :__value__), do: o
  defp inner(_, _, _), do: throw(:rails)

  defp name({:sym, k}), do: k
  defp name(k) when is_binary(k), do: k
  defp name(_), do: throw(:rails)

  defp masked?(k, tree, others), do: word?(k, tree) or Enum.any?(others, &Regexp.match_p(&1, k, nil))

  defp word?(<<c, rest::binary>> = k, tree) when c < 128, do: starts?(k, tree) or word?(rest, tree)
  defp word?(<<>>, _), do: false
  # (the Kelvin sign is a k in any case, as Ruby's regexps have it)
  defp word?(_, _), do: throw(:rails)

  defp starts?(_, true), do: true

  defp starts?(<<c, rest::binary>>, tree) do
    c = if c in ?A..?Z, do: c + 32, else: c

    case tree do
      %{^c => t} -> starts?(rest, t)
      _ -> false
    end
  end

  defp starts?(<<>>, _), do: false
end
