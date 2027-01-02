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

  alias RuBEAM.{Holder, Obj}
  alias RuBEAM.Native.Params
  alias RuBEAM.Values

  # options of a path helper that say where the application is, that only Rails knows what to do with, and that name
  # another controller
  @of_host for k <- ~w(host protocol port subdomain domain tld_length only_path), do: {:sym, k}
  @reserved for k <- ~w(trailing_slash anchor params script_name original_script_name user password path_params _recall), do: {:sym, k}
  @of_controller [{:sym, "controller"}, {:sym, "action"}]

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
  defp segment(s) when is_binary(s) and s != "", do: escape(s)
  defp segment(_), do: nil

  defp escape(s), do: if(unescaped?(s), do: s, else: for(<<c <- s>>, into: "", do: if(plain_char(c), do: <<c>>, else: percent(c))))

  defp unescaped?(<<c, rest::binary>>) when plain_char(c), do: unescaped?(rest)
  defp unescaped?(rest), do: rest == ""

  @doc """
  What a path helper's path is made of, kept by the helper: the route's segment keys in order, those it
  requires, its defaults (its options too), the keys a scope gave it, its text (`"/shops/"`, a key, the
  list of an optional group's parts), the regexps its required segments must match, and whether Rails has its
  shorter way for it (OptimizedUrlHelper), which gives arguments to the required segments alone.
  nil for what `general/4` can't do.
  """
  def plan(segments, required, {:hash, defaults}, scoped, template, {:hash, tests}, short?) when is_list(defaults) and is_list(tests) do
    own = Enum.map(defaults, &elem(&1, 0))

    if Enum.uniq(segments) == segments and not Enum.any?(own, &(&1 in @reserved)) and Enum.all?(defaults, fn {_, v} -> text(v) != :other end) do
      size = if {:sym, "format"} in segments, do: length(segments) - 1, else: length(segments)
      {:path_plan, segments, required, defaults, own, scoped, template, size, Enum.take(segments, length(required)) == required, tests, short?}
    end
  end

  def plan(_, _, _, _, _, _, _), do: nil

  @doc """
  What every path of a page has in common, from the page's `url_options`: where the application is mounted, the
  options that aren't the host's (a locale), and the request's own parameters. `given?`: has it default_url_options?
  nil when there's more to it, for Rails to do: with options from elsewhere than these (`optimized?`, an application's own
  url_options), some of its paths have them and some don't.
  """
  def base({:hash, options}, root, given?, optimized?) when is_list(options) do
    {recall, options} = List.keytake(options, {:sym, "_recall"}, 0) |> then(&if(&1, do: {elem(elem(&1, 0), 1), elem(&1, 1)}, else: {nil, options}))
    {script, rest} = List.keytake(options, {:sym, "script_name"}, 0) |> then(&if(&1, do: {elem(elem(&1, 0), 1), elem(&1, 1)}, else: {nil, options}))
    extra = Enum.reject(rest, fn {k, _} -> k in @of_host end)
    script = script || root
    recall = recall || {:hash, []}

    if (extra == [] or not optimized?) and is_binary(script) and match?({:hash, l} when is_list(l), recall) and Enum.all?(extra, &match?({{:sym, _}, _}, &1)) and
         not Enum.any?(extra, fn {k, _} -> k in @reserved or k in @of_controller end),
       do: {:path_base, String.replace_suffix(script, "/", ""), Enum.map(options, &elem(&1, 0)), extra, elem(recall, 1), given? == true}
  end

  def base(_, _, _, _), do: nil

  @doc """
  The path of a helper called with `args` and `options` (a Hash, or nil), as RouteSet#url_for makes it
  (UrlHelper#handle_positional_args, Journey::Formatter#generate, ActionDispatch::Http::URL.path_for).
  nil: an argument isn't a string, a number or a symbol (ask its to_param); false: Rails knows.
  """
  def general({:path_plan, segments, required, defaults, own, scoped, template, size, first?, tests, short?}, {:path_base, script, keys, extra, recall, given?}, args, options) do
    given = pairs(options)
    n = length(args)

    cond do
      given == nil ->
        false

      # (before its arguments are asked for their to_param, which Rails would ask again)
      rails?(given) ->
        false

      not Enum.all?(args, &(text(&1) != :other)) ->
        nil

      short? and (options == nil or (given == [] and first?)) and extra == [] and n == length(required) and (first? or not given?) ->
        finish(Enum.zip(required, args), [], segments, required, [], [], template, tests, script, nil)

      true ->
        {anchor, given} = List.keytake(given, {:sym, "anchor"}, 0) |> then(&if(&1, do: {elem(elem(&1, 0), 1), elem(&1, 1)}, else: {nil, given}))
        takes = if n < size, do: (segments -- keys) -- own, else: segments
        takes = Enum.reject(takes, &List.keymember?(given, &1, 0))

        cond do
          Enum.any?(given, fn {_, v} -> text(v) == :other end) or Enum.any?(extra, fn {_, v} -> text(v) == :other end) -> nil
          true -> extra |> put(defaults) |> put(Enum.zip(takes, args)) |> put(given) |> finish(recall, segments, required, defaults, scoped, template, tests, script, anchor)
        end
    end
  end

  # (an option that only Rails knows what to do with)
  defp rails?(given), do: Enum.any?(given, fn {k, v} -> k in @reserved or k in @of_host or k in @of_controller or not match?({:sym, _}, k) or (k == {:sym, "anchor"} and not (v == nil or is_binary(v))) end)

  # --- a path helper called in compiled code ------------------------------------

  @again 1000

  @doc """
  The path of `shop_path(shop)` in a view, straight from its compiled code: what method_missing, the route set and the
  helper would come to (shims/patches/action_dispatch/routing/route_set.after.rb), for a helper that a view has used
  (`note/3`) since a method was last defined or a route drawn. nil: they do it.
  """
  def quick(env, %Obj{class: c, ivars: iv}, name, args, options) when options == nil or is_list(options) do
    with {methods, drawn, _, pieces, count, tests, first?, plan} <- :persistent_term.get({__MODULE__, :quick, c, name}, nil),
         true <- methods == RuBEAM.MethodCache.version() and drawn == drawn(),
         {:path_base, script, _, extra, _, given?} = base <- kept_base(iv) do
      if pieces != nil and options == nil and extra == [] and (first? or not given?) and length(args) == count and Enum.all?(args, &asks?/1),
        do: written(pieces, args, tests, env, [script]),
        else: asked(plan, base, args, options || [], env)
    else
      _ -> nil
    end
  end

  def quick(_, _, _, _, _), do: nil

  # (nothing is asked for its to_param before it's known that Rails won't ask it again)
  defp asked(plan, base, args, options, env) do
    with false <- rails?(options),
         true <- Enum.all?(args, &asks?/1) and Enum.all?(options, fn {_, v} -> asks?(v) end),
         args when is_list(args) <- params(args, env),
         options when is_list(options) <- options(options, env),
         path when is_binary(path) <- general(plan, base, args, {:hash, options}) do
      path
    else
      _ -> nil
    end
  end

  # (a view's, while it has the controller, request and script name it was worked out for: rubeam/app_routes.rb)
  defp kept_base(iv) do
    with {:path_base, _, _, _, _, _} = base <- Holder.get(iv, :"@__path_base"),
         %Obj{ivars: controller} = c <- Holder.get(iv, :"@_controller"),
         true <- Holder.get(iv, :"@__path_base_for") == c,
         %Obj{ivars: request} = r <- Holder.get(controller, :"@_request"),
         true <- Holder.get(iv, :"@__path_base_request") == r,
         true <- Holder.get(iv, :"@__path_base_drawn") == drawn(),
         true <- Holder.get(iv, :"@__path_base_script") == script_name(Holder.get(request, :"@env")),
         do: base
  end

  defp script_name({:mhash, %{"SCRIPT_NAME" => s}, _}), do: s
  defp script_name({:hash, l}), do: (case List.keyfind(l, "SCRIPT_NAME", 0) do {_, s} -> s; _ -> "" end)
  defp script_name(%Obj{ivars: %{__value__: v}}), do: script_name(v)
  defp script_name(%Obj{ivars: %{__holder__: _} = iv}), do: with(v when is_tuple(v) <- Holder.get(iv, :__value__), do: script_name(v))
  defp script_name(_), do: nil

  defp written([text | pieces], args, tests, env, acc) when is_binary(text), do: written(pieces, args, tests, env, [acc | text])

  defp written([key | pieces], [arg | args], tests, env, acc) do
    with v when is_binary(v) and v != "" <- param(arg, env), true <- passes?(tests, key, v), do: written(pieces, args, tests, env, [acc | escape(v)]), else: (_ -> nil)
  end

  defp written([], [], _, _, acc), do: IO.iodata_to_binary(acc)

  defp passes?([], _, _), do: true
  defp passes?(tests, key, v), do: Enum.all?(tests, fn {k, re} -> k != key or RuBEAM.Regexp.match(re, v) != nil end)

  defp params([], _), do: []
  defp params([arg | args], env), do: with(v when v != :other <- param(arg, env), l when is_list(l) <- params(args, env), do: [v | l])

  defp options([], _), do: []
  defp options([{k, v} | l], env), do: with(v when v != :other <- param(v, env), l when is_list(l) <- options(l, env), do: [{k, v} | l])

  # an argument's to_param; :other for a Hash, an Array and what else Rails looks at
  defguardp own_param(m, c, iv) when m != nil and c != "ActionController::Parameters" and not is_map_key(iv, :__value__)

  defp asks?(%Obj{mod: m, class: c, ivars: iv}) when own_param(m, c, iv), do: true
  defp asks?(v), do: text(v) != :other

  defp param(%Obj{mod: m, class: c, ivars: iv} = o, env) when own_param(m, c, iv),
    do: text(RuBEAM.Runtime.call(env, o, :to_param, "to_param", [], nil, nil))

  defp param(v, _), do: text(v)

  @doc """
  nil when `quick/5` knows the helper as it is now, or can't use it. Otherwise which methods and routes there are: what
  the caller finds out after asking, and gives to `note/4`, is of those or newer.
  """
  def unnoted(%Obj{class: c, ivars: iv}, {:sym, name}) do
    now = {RuBEAM.MethodCache.version(), drawn()}

    case :persistent_term.get({__MODULE__, :quick, c, String.to_atom(name)}, nil) do
      # (known, and not for quick/5 all the same: a view that isn't the code's self)
      {methods, drawn, _, _, _, _, _, _} when {methods, drawn} == now -> nil
      _ -> if Holder.get(iv, :"@__path_base") != nil, do: {:routes_at, now}
    end
  end

  def unnoted(_, _), do: nil

  @doc "a view's class has no method of this name, and the helper has this plan: for quick/5"
  def note(%Obj{class: c}, {:sym, name}, {:path_plan, _, required, _, _, _, template, _, first?, tests, short?} = plan, {:routes_at, now}) do
    key = {__MODULE__, :quick, c, String.to_atom(name)}
    note(key, :persistent_term.get(key, nil), now, required, template, first?, tests, short?, plan)
    nil
  end

  defp note(key, known, {methods, drawn}, required, template, first?, tests, short?, plan) do
    now = System.monotonic_time(:millisecond)
    texts = for t <- template, is_binary(t) or match?({:sym, _}, t), do: t
    # (an optional group is written when it's given, and what's required stands outside of them, in order)
    # (one of text alone, `foo(/bar)`, is always written: general/4 does)
    always = Enum.any?(template, &(is_list(&1) and not Enum.any?(&1, fn p -> match?({:sym, _}, p) end)))
    pieces = if short? and not always and for({:sym, _} = k <- texts, do: k) == required, do: texts
    made = {methods, drawn, now, pieces, length(required), tests, first?, plan}

    # (replacing one makes the VM scan every process: a second apart at least, as in Facts)
    case known do
      nil -> RuBEAM.Once.put(key, made)
      {_, _, at, _, _, _, _, _} when now - at >= @again -> :persistent_term.put(key, made)
      _ -> nil
    end
  end

  @doc "a route was added, all were taken away, or their defaults changed: what a view keeps of them is of before"
  def redrawn, do: (:atomics.add(drawing(), 1, 1); nil)

  @doc "how many times that was"
  def drawn, do: :atomics.get(drawing(), 1)

  defp drawing do
    with nil <- :persistent_term.get({__MODULE__, :drawing}, nil), do: RuBEAM.Once.put({__MODULE__, :drawing}, :atomics.new(1, []))
  end

  defp pairs(nil), do: []
  defp pairs({:hash, l}) when is_list(l), do: l
  defp pairs(_), do: nil

  defp put(all, more), do: Enum.reduce(more, all, fn {k, v}, all -> List.keystore(all, k, 0, {k, v}) end)

  defp finish(options, recall, segments, required, defaults, scoped, template, tests, script, anchor) do
    # (the segments up to the last one given, and those the route needs)
    last =
      segments
      |> Enum.with_index(1)
      |> Enum.reduce(0, fn {k, i}, last ->
        case List.keyfind(options, k, 0) do
          {_, v} when v != nil -> i
          nil -> if(k in scoped and value(recall, k) != nil, do: i, else: last)
          _ -> if(value(recall, k) != nil, do: i, else: last)
        end
      end)

    kept = Enum.take(segments, last) ++ Enum.reject(required, &(&1 in Enum.take(segments, last)))

    parts =
      for k <- kept, v = text(if(List.keymember?(options, k, 0), do: value(options, k), else: value(recall, k))), do: {k, v}

    cond do
      Enum.any?(parts, fn {_, v} -> v == :other end) -> false
      Enum.any?(required, &(value(parts, &1) in [nil, ""])) -> false
      Enum.any?(tests, fn {k, re} -> RuBEAM.Regexp.match(re, value(parts, k)) == nil end) -> false
      true -> write(options, parts, segments, required, defaults, template, script, anchor)
    end
  end

  defp write(options, parts, segments, required, defaults, template, script, anchor) do
    query =
      for {{:sym, name} = k, v} <- options, v != nil, not List.keymember?(parts, k, 0), not List.keymember?(defaults, k, 0), do: [cgi(name), ?=, cgi(text(v))]

    parts = Enum.reject(parts, fn {k, v} -> k not in required and String.trim(v) == "" end)
    parts = if defaults == [], do: parts, else: without_defaults(Enum.reverse(segments), parts, required, defaults)

    case fill(template, parts) do
      nil -> false
      path -> IO.iodata_to_binary([script, path, query(query), fragment(anchor)])
    end
  end

  # (an optional segment at the end that is the route's default isn't written)
  defp without_defaults([], parts, _, _), do: parts

  defp without_defaults([k | rest], parts, required, defaults) do
    v = value(parts, k)
    d = text(value(defaults, k))

    cond do
      d == nil and v != nil -> parts
      (v || "") != (d || "") -> without_defaults(rest, parts, required, defaults)
      k in required -> parts
      true -> without_defaults(rest, List.keydelete(parts, k, 0), required, defaults)
    end
  end

  defp fill(template, parts) do
    Enum.reduce_while(template, [], fn
      text, acc when is_binary(text) ->
        {:cont, [acc | text]}

      {:sym, _} = k, acc ->
        case value(parts, k) do
          nil -> {:halt, nil}
          v -> {:cont, [acc | escape(v)]}
        end

      group, acc ->
        if Enum.all?(group, &(not match?({:sym, _}, &1) or value(parts, &1) != nil)), do: {:cont, [acc | fill(group, parts)]}, else: {:cont, acc}
    end)
  end

  defp query([]), do: []
  defp query(pairs), do: [?? | pairs |> Enum.map(&IO.iodata_to_binary/1) |> Enum.sort() |> Enum.intersperse("&")]

  defp fragment(nil), do: []
  defp fragment(text), do: ["#" | for(<<c <- text>>, into: "", do: if(plain_char(c) or c in ~c"/?", do: <<c>>, else: percent(c)))]

  defp cgi(s), do: for(<<c <- s>>, into: "", do: if(c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in ~c"-._~", do: <<c>>, else: if(c == ?\s, do: "+", else: percent(c))))
  defp percent(c), do: "%" <> Base.encode16(<<c>>)

  defp value(pairs, k) do
    case List.keyfind(pairs, k, 0) do
      {_, v} -> v
      nil -> nil
    end
  end

  # a value's to_param, where the program can't have one of its own
  defp text(nil), do: nil
  defp text(s) when is_binary(s), do: s
  defp text(n) when is_integer(n), do: Integer.to_string(n)
  defp text({:sym, s}) when is_binary(s), do: s
  defp text(_), do: :other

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
