defmodule RuBEAM.Native.Routes do
  @moduledoc """
  Route matching as Phoenix does it: every route becomes function clauses, and
  the BEAM's pattern matching finds the one for a request.

      get "/users/:id(.:format)", …   # route 3

      def match(from, "GET", [{"users"}, {id}]) when from <= 3, do: [3, [["id", id]]]
      def match(from, "GET", [{"users"}, [{id}, {format}]]) when …, do: [3, [["id", id], ["format", format]]]

  The path is split on "/": a segment is `{text}`, `{}` when empty, and the list
  of its parts when it has dots. So a `:param` (which takes no dots and isn't
  empty) and a trailing `.:format` need neither a regexp nor a guard.

  Rails routes can ask for more than patterns express: a requirement
  (`id: /\\d+/`), a glob, a parameter next to a literal. Such a route's clause
  matches what its pattern can tell (its literal start at least) and returns
  `[index, nil]`: the caller runs the route's regexp. When that fails, or the
  route's other constraints do, or its app answers "pass", the search goes on
  from the next route: `from`.

  Precedence is clause order, as in both Rails and Phoenix.
  """

  alias RuBEAM.Native.Params
  alias RuBEAM.Values

  # more optional parts than this in one route: its regexp decides
  @max_shapes 16

  @doc """
  Compile routes to a module; its name. Each is `[verbs | nil, parts, anchored]`;
  parts: `["/"]`, `["lit", s]`, `["dot"]`, `["sym", name, requirement | nil]`,
  `["star", name]`, `["group", parts]`, `["other"]`.
  """
  def compile(routes) do
    mod = Module.concat(RuBEAM.Routes, "R" <> (:crypto.hash(:sha256, :erlang.term_to_binary(routes)) |> Base.encode16() |> binary_part(0, 20)))

    if not Code.ensure_loaded?(mod) do
      clauses = routes |> Enum.with_index() |> Enum.flat_map(fn {r, i} -> clauses(r, i) end)

      quoted =
        quote do
          defmodule unquote(mod) do
            @moduledoc false
            # routes are compiled when the program boots, and these passes take
            # most of that time without making the match faster
            @compile [:no_copt, :no_ssa_opt, :no_bool_opt, :no_type_opt, :no_bsm_opt, :no_postopt]
            unquote_splicing(clauses)
            def match(_, _, _), do: nil
          end
        end

      opts = Code.compiler_options()
      Code.compiler_options(infer_signatures: false, debug_info: false, docs: false, ignore_module_conflict: true)

      try do
        # (a route that an earlier one shadows is a clause that never matches)
        {beams, _} = Code.with_diagnostics(fn -> Code.compile_quoted(quoted, "routes") end)
        # the next boot finds the module loaded
        RuBEAM.Cache.compiled(mod, beams)
      after
        Code.compiler_options(opts)
      end
    end

    mod
  end

  @doc """
  The first route at or after `from` for this verb and path: `[index, params]`
  (params: `[[name, value], …]`, or nil when the route's regexp must check), or
  nil. verb `"HEAD!"`: only routes that name HEAD.
  """
  def find(mod, verb, path, from), do: mod.match(from, verb, split(path))

  @doc "a list to take elements of by index"
  def table(list), do: {:route_table, List.to_tuple(list)}

  @doc "as find/4, with the route itself from the table instead of its index"
  def find_route(mod, {:route_table, t}, verb, path, from) do
    case mod.match(from, verb, split(path)) do
      [i, params] -> [elem(t, i), params]
      nil -> nil
    end
  end

  @doc "what enter/3 needs of each route: `[route, defaults]`, or nil when a match leaves something to check"
  def entries(list), do: {:route_entries, list |> Enum.map(&entry/1) |> List.to_tuple()}

  defp entry([route, {:hash, defaults}]), do: {route, defaults}
  defp entry(_), do: nil

  @verbs ~w(GET POST PUT PATCH DELETE)

  @doc """
  The route of a request as it comes and its path parameters, `[route, params]`, asked of
  `env` before there's a request object. Nil when it isn't that simple: no route, a path to
  normalize or unescape, a constraint, parameters from an earlier match.
  """
  def enter(mod, {:route_entries, entries}, env) do
    with verb when verb in @verbs <- Params.at(env, "REQUEST_METHOD"),
         path when is_binary(path) <- Params.at(env, "PATH_INFO"),
         true <- Params.normalized(path),
         [i, found] when found != nil <- mod.match(0, verb, split(path)),
         {route, defaults} <- elem(entries, i) do
      [route, Values.mh({:hash, Enum.reduce(found, defaults, fn [name, value], params -> Values.h_put(params, {:sym, name}, value) end)})]
    else
      _ -> nil
    end
  end

  @doc """
  A URL helper's path: `parts` are the route's text and the indexes of the arguments that go
  between. Nil when an argument isn't a string or an integer, or is empty (Rails has a message).
  """
  def path(script_name, parts, args) do
    case join(parts, args) do
      nil -> nil
      path when script_name == "" -> IO.iodata_to_binary(path)
      path when is_binary(script_name) -> IO.iodata_to_binary([String.replace_suffix(script_name, "/", "") | path])
      _ -> nil
    end
  end

  defp join([], _), do: []

  defp join([text | parts], args) when is_binary(text) do
    with rest when rest != nil <- join(parts, args), do: [text | rest]
  end

  defp join([i | parts], args) do
    with text when text != nil <- segment(:lists.nth(i + 1, args)), rest when rest != nil <- join(parts, args), do: [text | rest]
  end

  # (what RFC 3986 allows in a segment, as in Journey's UriEncoder::SEGMENT)
  defguardp plain_char(c) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in ~c"-._~!$&'()*+,;=:@"

  defp segment(n) when is_integer(n), do: Integer.to_string(n)
  defp segment(s) when is_binary(s) and s != "", do: if(unescaped?(s), do: s, else: for(<<c <- s>>, into: "", do: if(plain_char(c), do: <<c>>, else: "%" <> Base.encode16(<<c>>))))
  defp segment(_), do: nil

  defp unescaped?(<<c, rest::binary>>) when plain_char(c), do: unescaped?(rest)
  defp unescaped?(rest), do: rest == ""

  @doc "the Elixir source of the clauses, to look at"
  def source(routes) do
    for {r, i} <- Enum.with_index(routes), c <- clauses(r, i), into: "", do: Macro.to_string(c) <> "\n"
  end

  def split("/" <> path), do: split(path)
  def split(""), do: []

  def split(path) do
    for s <- :binary.split(path, "/", [:global]) do
      case :binary.split(s, ".", [:global]) do
        [_] -> part(s)
        parts -> Enum.map(parts, &part/1)
      end
    end
  end

  defp part(""), do: {}
  defp part(s), do: {s}

  # --- one route -------------------------------------------------------------
  defp clauses([verbs, parts, anchored], i) do
    shapes = expand(parts)

    heads =
      if length(shapes) > @max_shapes,
        do: [{quote(do: _), [], nil}],
        else: Enum.map(shapes, &head(&1, anchored))

    heads =
      if Enum.any?(heads, &(elem(&1, 2) == nil)) and length(heads) > 1,
        # one optional part needs the regexp: it decides for all of them, as
        # the regexp prefers shapes by its own rules
        do: Enum.map(heads, fn {pat, _guards, _} -> {blank(pat), [], nil} end),
        else: heads

    for {pat, guards, params} <- Enum.uniq(heads), {vpat, vguard} <- verb(verbs) do
      from = Macro.var(:from, __MODULE__)
      guard = Enum.reduce(vguard ++ guards, quote(do: unquote(from) <= unquote(i)), &quote(do: unquote(&2) and unquote(&1)))
      result = [i, params && Enum.map(params, fn {n, v} -> [n, v] end)]
      quote(do: def(match(unquote(from), unquote(vpat), unquote(pat)) when unquote(guard), do: unquote(result)))
    end
  end

  # a route for every verb isn't one that names HEAD
  defp verb(nil), do: (v = Macro.var(:verb, __MODULE__); [{v, [quote(do: unquote(v) != "HEAD!")]}])
  defp verb(vs), do: Enum.map(vs, &{if(&1 == "HEAD", do: "HEAD!", else: &1), []})

  # the optional parts: with, then without (a regexp's `(…)?` is greedy)
  defp expand([]), do: [[]]
  defp expand([["group", inner] | rest]), do: (r = expand(rest); for(a <- expand(inner), b <- r, do: a ++ b) ++ r)
  defp expand([p | rest]), do: for(b <- expand(rest), do: [p | b])

  # --- one shape: {pattern, guards, params | nil} ------------------------------
  defp head(parts, anchored) do
    segs = parts |> segments() |> Enum.reject(&(&1 == []))
    {pats, guards, params, open?} = walk(segs, 0, [], [], [], anchored)

    cond do
      open? -> {open_list(pats), guards, nil}
      params == nil -> {pats, guards, nil}
      true -> {pats, guards, params}
    end
  end

  # (a glob's value may hold slashes: its segment is the last one looked at)
  defp segments(parts) do
    parts
    |> Enum.reduce([[]], fn
      ["/"], acc -> [[] | acc]
      p, [seg | acc] -> [[p | seg] | acc]
    end)
    |> Enum.map(&Enum.reverse/1)
    |> Enum.reverse()
  end

  # `open?`: the list pattern stops here, the regexp checks the rest
  defp walk([], _, pats, guards, params, true), do: {Enum.reverse(pats), guards, params && Enum.reverse(params), false}
  defp walk([], _, pats, guards, _, false), do: {Enum.reverse(loosen(pats)), guards, nil, true}

  defp walk([seg | rest], n, pats, guards, params, anchored) do
    case segment(seg, n) do
      :open ->
        {Enum.reverse(pats), guards, nil, true}

      {:check, pat, gs, n} ->
        walk(rest, n, [pat | pats], guards ++ gs, nil, anchored)

      {pat, gs, ps, n} ->
        walk(rest, n, [pat | pats], guards ++ gs, params && Enum.reverse(ps) ++ params, anchored)
    end
  end

  # an unanchored route (`mount`) ends at a word boundary: "/blog" also starts
  # "/blog.rss" and "/blog-2"
  defp loosen([_ | pats]), do: pats
  defp loosen([]), do: []

  # parts of one segment, split on dots like the path's
  defp segment(seg, n) do
    pieces = seg |> Enum.chunk_by(&(&1 == ["dot"])) |> dotted()

    cond do
      Enum.any?(seg, &(hd(&1) in ["star", "other"])) -> :open
      Enum.any?(seg, &(match?(["sym", _, req] when req != nil, &1) and not plain?(Enum.at(&1, 2)))) -> :open
      # `:a:b`, `user-:id`: only the number of dots is known
      Enum.any?(pieces, &(length(&1) != 1)) -> loose(length(pieces), n)
      true -> strict(pieces, n)
    end
  end

  defp dotted(chunks) do
    chunks
    |> Enum.reduce([[]], fn
      [["dot"] | _] = dots, acc -> List.duplicate([], length(dots)) ++ acc
      ps, [_ | acc] -> [ps | acc]
    end)
    |> Enum.reverse()
    # "a" "b" are one literal
    |> Enum.map(fn ps ->
      ps
      |> Enum.chunk_by(&hd/1)
      |> Enum.flat_map(fn
        [["lit", _] | _] = ls -> [["lit", Enum.map_join(ls, &Enum.at(&1, 1))]]
        other -> other
      end)
    end)
  end

  defp loose(1, n), do: {:check, quote(do: {_}), [], n}
  defp loose(k, n), do: {:check, List.duplicate(quote(do: _), k), [], n}

  defp strict(pieces, n) do
    {pats, {guards, params, check?, n}} =
      Enum.map_reduce(pieces, {[], [], false, n}, fn
        [["lit", s]], acc -> {quote(do: {unquote(s)}), acc}
        [["sym", name, req]], {gs, ps, c, n} ->
          v = var(n)
          {quote(do: {unquote(v)}), {gs, ps ++ [{name, v}], c or req != nil, n + 1}}
      end)

    pat = if match?([_], pats), do: hd(pats), else: pats
    if check?, do: {:check, pat, guards, n}, else: {pat, guards, params, n}
  end

  defp var(n), do: Macro.var(:"arg#{n}", __MODULE__)

  # a requirement that can't match "/" or ".": \d+, [a-z]+, en|fi
  defp plain?({:regex, src, _}), do: Regex.match?(~r/\A(?:\\[dwh]|\[(?!\^)(?:[\w-]|\\[dwh])+\]|\w|[|+*?]|\(\?:|\)|\{[\d,]+\})+\z/, src)
  defp plain?(s) when is_binary(s), do: Regex.match?(~r/\A[\w|-]+\z/, s)
  defp plain?(_), do: false

  defp open_list([]), do: quote(do: _)
  defp open_list(pats), do: Enum.reduce(Enum.reverse(pats), quote(do: _), fn p, tail -> [{:|, [], [p, tail]}] end)

  # without guards: variables that nothing reads
  defp blank(pat) do
    Macro.prewalk(pat, fn
      {name, _, __MODULE__} when is_atom(name) -> quote(do: _)
      x -> x
    end)
  end
end
