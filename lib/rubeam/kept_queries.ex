defmodule RuBEAM.KeptQueries do
  @moduledoc """
  Queries written out in the program, `Post.where(id: x).order(:id).to_a`: only
  their values differ from one run to the next, so the SQL is made once, as
  Ecto does with its queries at compile time. The chain becomes

      Post.__kept_query("where(id:).order(:id)", ["id"], [x]) { |v| Post.where(id: v[0]).order(:id) }

  and shims/patches/active_record/querying.after.rb keeps the statement in
  Rails' own statement cache (`find`'s), or runs the block as written when the
  statement would depend on more than the values.

  Only the application's code, and chains on a constant that end in a bare
  `to_a`, `first`, `last`, `exists?` or `count`, in `each`, `map` and the like with a block, or in `pluck` of literal symbols
  (its last argument is then their array), and are made of: `where(column: value, …)`,
  `order` by literal symbols, `limit` with a literal number (before `to_a`), and
  the model's scopes that take nothing and are written with literals only
  (`scope :live, -> { where(live: true).order(:id) }`). `Post.first` and the like,
  with nothing between, when Post is seen to be a model.

  And chains on an association, `shop.products.listed.order(:id).limit(20).to_a`, as

      shop.products.__kept_through("listed.order(:id).limit(20).:to_a", [], [], :to_a, ["Product"]) { |on, v| on.listed.order(:id).limit(20) }

  for a name that the application gives a `has_many`. What `shop` is isn't known here: collection_association.after.rb
  asks when it runs. With scopes in the chain the models come along whose scopes of these names are written with literals.
  """
  alias RuBEAM.Loader

  @param "__kept_values"
  @on "__kept_on"

  @ends ~w(to_a first last exists? count)

  # what a relation has its records do: `shop.products.order(:id).each { … }` keeps the query before it
  # (not each_with_index, which returns the relation)
  @each ~w(each map flat_map filter_map each_with_object index_by group_by sort_by to_h)

  def run(stmts) do
    if Enum.any?(stmts, &active_record?/1) do
      Process.put(__MODULE__, models(stmts))
      many = many(stmts, MapSet.new())
      Process.put({__MODULE__, :many}, many)
      Process.put({__MODULE__, :defined}, if(MapSet.size(many) == 0, do: {many, many}, else: defined(stmts)))
      out = Enum.map(stmts, &walk/1)
      Process.delete(__MODULE__)
      Process.delete({__MODULE__, :many})
      Process.delete({__MODULE__, :defined})
      RuBEAM.ChangedTypes.run(out)
    else
      stmts
    end
  end

  # the application's models, by name -> the scopes whose SQL is always the same
  # (a class reopened needn't name its superclass again)
  defp models(stmts) do
    all = classes(stmts, [])
    models = for {n, true, _} <- all, into: MapSet.new(), do: n
    # (and those given from outside the class: in a module, `Item.class_eval do … end`, `base.scope :x, …`)
    concerns = outside(stmts, [])

    for {n, body} <- Enum.group_by(all, &elem(&1, 0), &elem(&1, 2)), n in models, into: %{} do
      # (a later definition counts, in the class opened again or in a concern: one that isn't literal leaves none)
      other = other_scopes(body, []) ++ concerns
      fixed = body |> Enum.map(&fixed_scopes/1) |> Enum.reduce(%{}, &Map.merge/2)
      {n, if(:any in other, do: %{}, else: Map.drop(fixed, other))}
    end
  end

  # in a class only what's given to another one: its own scopes are its own
  defp outside(l, acc) when is_list(l), do: Enum.reduce(l, acc, &outside/2)
  defp outside(%{"type" => "class_node"} = c, acc), do: given(c["body"], acc)
  defp outside(n, acc), do: other_scopes(n, acc)

  defp given(%{"type" => "call_node", "name" => n, "receiver" => %{}, "block" => %{} = b}, acc) when n in ["class_eval", "class_exec", "instance_eval", "instance_exec"], do: other_scopes(b, acc)
  defp given(%{"type" => "call_node", "name" => n, "receiver" => %{}} = c, acc) when n in ["scope", "send", "public_send", "__send__"], do: other_scopes(c, acc)
  defp given(%{} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> if(is_map(v) or is_list(v), do: given(v, acc), else: acc) end)
  defp given(l, acc) when is_list(l), do: Enum.reduce(l, acc, &given/2)
  defp given(_, acc), do: acc

  # names of scopes that aren't written with literals only (:any: one whose name is made), and of methods, which may be in
  # a scope's place; a library's own methods aside
  defp other_scopes(l, acc) when is_list(l), do: Enum.reduce(l, acc, &other_scopes/2)

  defp other_scopes(%{"type" => "call_node", "name" => "scope", "arguments" => %{"arguments" => [name, %{"type" => t} | _]}} = c, acc) when t in ["lambda_node", "call_node", "local_variable_read_node", "constant_read_node", "constant_path_node"] do
    cond do
      not Loader.app_node?(c) and name["type"] not in ["symbol_node", "string_node"] -> acc
      name["type"] not in ["symbol_node", "string_node"] -> [:any | acc]
      map_size(fixed_scopes([%{c | "receiver" => nil}])) == 1 -> acc
      true -> [name["unescaped"] | acc]
    end
  end

  defp other_scopes(%{"type" => "call_node", "name" => n, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => to} | args]}} = c, acc)
       when n in ["send", "public_send", "__send__"] and to in ["scope", "define_method", "define_singleton_method"],
       do: other_scopes(%{c | "name" => to, "arguments" => %{c["arguments"] | "arguments" => args}}, acc)

  defp other_scopes(%{"type" => "def_node", "name" => n} = d, acc), do: other_scopes(d["body"], if(Loader.app_node?(d), do: [n | acc], else: acc))
  defp other_scopes(%{"type" => "call_node", "name" => n, "arguments" => %{"arguments" => args}} = c, acc) when n in ["define_singleton_method", "define_method"],
    do: other_scopes(c["block"], if(Loader.app_node?(c), do: names(args) ++ acc, else: acc))

  defp other_scopes(%{} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> if(is_map(v) or is_list(v), do: other_scopes(v, acc), else: acc) end)
  defp other_scopes(_, acc), do: acc

  # A chain's receiver may be something else than an association: `page.items`, a query builder that changes itself in
  # `where`, which a block's parameter would lose. So no chain is taken whose reader (`items`) is also defined otherwise,
  # if something but Active Record may define a name of its calls: in the application in any way, in a library by `def`.
  # (:all: every name, by a method_missing or a define_method of a name that's made.)
  @query ~w(where order limit)
  @known ~w(ActiveRecord Arel ActiveModel ActiveSupport ActionCable Mail Net)
  @readers ~w(attr attr_reader attr_accessor)
  @definers ~w(define_method alias_method delegate def_delegator def_delegators def_instance_delegator def_instance_delegators instance_delegate class_attribute mattr_reader mattr_accessor cattr_reader cattr_accessor)

  # {names defined, names that a reader has}
  defp defined(stmts), do: defined(stmts, {MapSet.new(), MapSet.new()})

  defp defined(l, acc) when is_list(l), do: Enum.reduce(l, acc, &defined/2)

  defp defined(%{"type" => t, "constant_path" => path} = n, acc) when t in ["class_node", "module_node"],
    do: if(path["name"] in @known and path["parent"] == nil, do: acc, else: defined([n["superclass"], n["body"]], acc))

  defp defined(%{"type" => "def_node", "name" => n} = d, {calls, readers}) do
    own? = Loader.app_node?(d)

    calls =
      cond do
        n == "method_missing" -> if(own?, do: MapSet.put(calls, :all), else: calls)
        # (a model's `def order`, a reader)
        n in @query and d["parameters"] == nil -> calls
        own? or n in @query -> MapSet.put(calls, n)
        true -> calls
      end

    defined(d["body"], {calls, MapSet.put(readers, if(n == "method_missing" and own?, do: :all, else: n))})
  end

  defp defined(%{"type" => "alias_node", "new_name" => name}, {calls, readers}), do: {MapSet.put(calls, name), MapSet.put(readers, name)}
  # (an association's own methods: its chains aren't kept)
  defp defined(%{"type" => "call_node", "name" => "has_many", "receiver" => nil}, acc), do: acc

  defp defined(%{"type" => "call_node", "arguments" => %{"arguments" => args}} = c, {calls, readers} = acc) do
    {name, args} = sent(c["name"], args)

    acc =
      cond do
        name in @readers and c["receiver"] == nil -> {calls, MapSet.union(readers, MapSet.new(names(args)))}
        name in @definers -> both(acc, args, Loader.app_node?(c))
        name in ["new", "define"] and c["receiver"]["name"] in ["Struct", "Data", "OpenStruct"] -> {calls, MapSet.union(readers, MapSet.new(names(args)))}
        true -> acc
      end

    defined([c["receiver"], args, c["block"]], acc)
  end

  defp defined(%{} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> if(is_map(v) or is_list(v), do: defined(v, acc), else: acc) end)
  defp defined(_, acc), do: acc

  defp both({calls, readers}, args, own?) do
    made = if match?([%{"type" => t} | _] when t not in ["symbol_node", "string_node"], args) and own?, do: [:all], else: []
    {MapSet.union(calls, MapSet.new(made ++ names(args))), MapSet.union(readers, MapSet.new(made ++ names(args)))}
  end

  # (`base.send(:scope, :x, …)`)
  defp sent(name, [%{"type" => "symbol_node", "unescaped" => n} | args]) when name in ["send", "__send__", "public_send"], do: {n, args}
  defp sent(name, args), do: {name, args}

  defp names(args), do: Enum.flat_map(args, fn
    %{"type" => t, "unescaped" => n} when t in ["symbol_node", "string_node"] -> [n]
    %{"type" => "keyword_hash_node", "elements" => els} -> for(%{"key" => %{"unescaped" => n}} <- els, do: n)
    _ -> []
  end)

  defp classes(l, acc) when is_list(l), do: Enum.reduce(l, acc, &classes/2)

  defp classes(%{"type" => "class_node", "constant_path" => %{"type" => "constant_read_node", "name" => n}} = c, acc) do
    model? = match?(%{"type" => t, "name" => s} when t in ["constant_read_node", "constant_path_node"] and s in ["Base", "ApplicationRecord"], c["superclass"])
    if Loader.library_line?(c["line"]), do: acc, else: [{n, model?, (c["body"] && c["body"]["body"]) || []} | acc]
  end

  defp classes(_, acc), do: acc

  # the names the application gives a has_many, in a model or a concern
  defp many(%{"type" => "call_node", "name" => "has_many", "receiver" => nil, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => n} | _]}} = c, acc),
    do: if(Loader.library_line?(c["line"]), do: acc, else: MapSet.put(acc, n))

  defp many(%{"type" => t, "line" => l} = n, acc) when t in ["class_node", "module_node"], do: if(Loader.library_line?(l), do: acc, else: many(n["body"], acc))
  defp many(%{} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> if(is_map(v) or is_list(v), do: many(v, acc), else: acc) end)
  defp many(l, acc) when is_list(l), do: Enum.reduce(l, acc, &many/2)
  defp many(_, acc), do: acc

  defp fixed_scopes(body) when is_list(body) do
    for %{"type" => "call_node", "name" => "scope", "receiver" => nil, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => n}, %{"type" => "lambda_node", "parameters" => nil, "body" => b}]}} <- body,
        match?(%{"body" => [_]}, b),
        fixed?(hd(b["body"])),
        into: %{},
        do: {n, true}
  end

  defp fixed_scopes(_), do: %{}

  # (no limit: `first` and `count` ask differently with one)
  defp fixed?(%{"type" => "call_node", "name" => n, "block" => nil, "safe_navigation" => false, "receiver" => r, "arguments" => %{"arguments" => [_ | _] = args}}) when n in ["where", "order"],
    do: (r == nil or fixed?(r)) and Enum.all?(args, &literal?/1)

  # (`where.not(…)`)
  defp fixed?(%{"type" => "call_node", "name" => "not", "block" => nil, "receiver" => %{"type" => "call_node", "name" => "where", "arguments" => nil, "receiver" => r}, "arguments" => %{"arguments" => [_ | _] = args}}),
    do: (r == nil or fixed?(r)) and Enum.all?(args, &literal?/1)

  defp fixed?(_), do: false

  defp literal?(%{"type" => t}) when t in ["string_node", "symbol_node", "integer_node", "true_node", "false_node", "nil_node"], do: true
  defp literal?(%{"type" => "array_node", "elements" => [_ | _] = els}), do: Enum.all?(els, &literal?/1)
  defp literal?(%{"type" => "keyword_hash_node", "elements" => els}), do: Enum.all?(els, &(match?(%{"type" => "assoc_node"}, &1) and literal?(&1["key"]) and literal?(&1["value"])))
  defp literal?(_), do: false

  defp active_record?(%{"type" => "module_node", "name" => "ActiveRecord"}), do: true
  defp active_record?(_), do: false

  defp walk(%{"type" => "call_node", "name" => ending, "receiver" => %{} = chain, "arguments" => nil, "block" => nil, "safe_navigation" => false} = n) when ending in @ends,
    do: ended(n, chain, ending, ":" <> ending)

  defp walk(%{"type" => "call_node", "name" => "pluck", "receiver" => %{} = chain, "arguments" => %{"arguments" => [_ | _] = names}, "block" => nil, "safe_navigation" => false} = n) do
    if Enum.all?(names, &match?(%{"type" => "symbol_node", "unescaped" => <<_, _::binary>>}, &1)),
      do: ended(n, chain, "pluck", inspect(Enum.map(names, & &1["unescaped"]))),
      else: descend(n)
  end

  defp walk(%{"type" => "call_node", "name" => name, "receiver" => %{"type" => "call_node"} = chain, "block" => %{} = block, "safe_navigation" => false} = n) when name in @each do
    # (the records are read where the receiver is: before the arguments, which may write some)
    case inert?(n["arguments"]) and inert?(block) and query(n, chain, "records", ":records") do
      false -> descend(n)
      nil -> descend(n)
      kept -> Map.new(n, fn {k, v} -> {k, if(k == "receiver", do: kept, else: walk(v))} end)
    end
  end

  defp walk(%{} = n), do: descend(n)
  defp walk(l) when is_list(l), do: Enum.map(l, &walk/1)
  defp walk(x), do: x

  # an argument, or a block, that does nothing when it's evaluated
  defp inert?(nil), do: true
  defp inert?(%{"type" => "arguments_node", "arguments" => args}), do: Enum.all?(args, &inert?/1)
  defp inert?(%{"type" => "block_argument_node", "expression" => e}), do: inert?(e)
  defp inert?(%{"type" => t, "elements" => els}) when t in ["array_node", "hash_node", "keyword_hash_node"], do: Enum.all?(els, &inert?/1)
  defp inert?(%{"type" => "assoc_node", "key" => k, "value" => v}), do: inert?(k) and inert?(v)
  # (`Hash.new(0)`)
  defp inert?(%{"type" => "call_node", "name" => "new", "block" => nil, "receiver" => %{"type" => "constant_read_node", "name" => c}, "arguments" => args}) when c in ["Hash", "Array", "Set"], do: inert?(args)
  defp inert?(%{"type" => t}), do: t in ~w(block_node string_node symbol_node integer_node float_node true_node false_node nil_node local_variable_read_node instance_variable_read_node)

  # (ending: the method's name; how: what __kept_query is told, as Ruby source)
  defp ended(n, chain, ending, how), do: query(n, chain, ending, how) || descend(n)

  defp query(n, chain, ending, how) do
    with false <- Loader.library_line?(n["line"]),
         {:ok, on, calls} <- chain(chain, []),
         true <- ending in ["to_a", "records"] or Enum.all?(calls, &(&1["name"] != "limit")),
         true <- ending != "records" or calls != [],
         {:ok, parts, {_, cols, vals}} <- parts(calls),
         {cols, vals} = {Enum.reverse(cols), vals |> Enum.reverse() |> Enum.map(&walk/1)} do
      case on do
        {:many, r, models} -> through(n, how, walk(r), models, parts, cols, vals)
        const -> kept(n, how, const, parts, cols, vals)
      end
    else
      _ -> nil
    end
  end

  defp descend(n), do: Map.new(n, fn {k, v} -> {k, walk(v)} end)

  # (`where.not(…)`: one call)
  defp chain(%{"type" => "call_node", "name" => "not", "block" => nil, "safe_navigation" => false, "arguments" => %{"arguments" => [_ | _]},
               "receiver" => %{"type" => "call_node", "name" => "where", "arguments" => nil, "block" => nil, "safe_navigation" => false, "receiver" => %{} = r} = where} = c, acc),
       do: chain(r, [Map.put(c, "__where", where) | acc])

  defp chain(%{"type" => "call_node", "receiver" => r, "block" => nil, "safe_navigation" => false, "arguments" => %{"arguments" => [_ | _]}} = c, acc), do: chain(r, [c | acc])

  defp chain(%{"type" => "call_node", "block" => nil, "safe_navigation" => false, "arguments" => nil} = c, acc) do
    with :error <- chain(c["receiver"], [c | acc]),
         true <- acc != [] and MapSet.member?(Process.get({__MODULE__, :many}), c["name"]),
         true <- an_association?(c["name"], acc),
         models when models != [] <- with_scopes(for %{"arguments" => nil, "name" => n} <- acc, do: n),
         do: {:ok, {:many, c, models}, acc},
         else: (on when is_tuple(on) -> on; _ -> :error)
  end

  defp chain(%{"type" => t} = const, acc) when t in ["constant_read_node", "constant_path_node"] do
    scopes = if t == "constant_read_node", do: Map.get(Process.get(__MODULE__), const["name"])

    cond do
      acc == [] -> if(scopes, do: {:ok, const, []}, else: :error)
      Enum.all?(acc, &(&1["arguments"] != nil or (scopes != nil and is_map_key(scopes, &1["name"])))) -> {:ok, const, acc}
      true -> :error
    end
  end

  defp chain(_, _), do: :error

  defp an_association?(reader, calls) do
    {defined, readers} = Process.get({__MODULE__, :defined})

    not (MapSet.member?(readers, reader) or MapSet.member?(readers, :all)) or
      not (MapSet.member?(defined, :all) or Enum.any?(calls, &(MapSet.member?(defined, &1["name"]) or (is_map_key(&1, "__where") and MapSet.member?(defined, "where")))))
  end

  # the models that have all of these scopes, always the same; nil: none are asked for
  defp with_scopes([]), do: nil
  defp with_scopes(names), do: for({model, scopes} <- Process.get(__MODULE__), Enum.all?(names, &is_map_key(scopes, &1)), do: model)

  # each call as {key text, call reading its values from the block's parameter}
  defp parts(calls) do
    Enum.reduce_while(calls, {:ok, [], {0, [], []}}, fn c, {:ok, done, st} ->
      case part(c, c["arguments"] && c["arguments"]["arguments"], st) do
        {:ok, text, c, st} -> {:cont, {:ok, done ++ [{text, c}], st}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp part(%{"name" => name} = c, [%{"type" => "keyword_hash_node", "elements" => els} = h], st) when name == "where" or is_map_key(c, "__where") do
    if Enum.all?(els, &match?(%{"type" => "assoc_node", "key" => %{"type" => "symbol_node"}, "value" => %{"type" => _}}, &1)) and
         Enum.all?(els, &(&1["value"]["type"] not in ["nil_node", "array_node", "hash_node", "range_node"])) do
      {els, st} =
        Enum.map_reduce(els, st, fn e, {i, cols, vals} ->
          {%{e | "value" => value(i, e["line"])}, {i + 1, [e["key"]["unescaped"] | cols], [e["value"] | vals]}}
        end)

      {:ok, name <> "(" <> Enum.map_join(els, ",", &(&1["key"]["unescaped"] <> ":")) <> ")", with_args(c, [%{h | "elements" => els}]), st}
    else
      :error
    end
  end

  defp part(%{"name" => "order"} = c, args, st) do
    texts =
      Enum.flat_map(args, fn
        %{"type" => "symbol_node", "unescaped" => s} -> [":" <> s]
        %{"type" => "keyword_hash_node", "elements" => els} -> Enum.map(els, &direction/1)
        _ -> [nil]
      end)

    if nil in texts, do: :error, else: {:ok, "order(" <> Enum.join(texts, ",") <> ")", c, st}
  end

  defp part(%{"name" => "limit"} = c, [%{"type" => "integer_node", "value" => n}], st), do: {:ok, "limit(#{n})", c, st}
  # (a scope that is always the same: `chain` checked)
  defp part(%{"name" => n} = c, nil, st), do: {:ok, n, c, st}
  defp part(_, _, _), do: :error

  defp direction(%{"type" => "assoc_node", "key" => %{"type" => "symbol_node", "unescaped" => k}, "value" => %{"type" => "symbol_node", "unescaped" => d}}), do: k <> ":" <> d
  defp direction(_), do: nil

  defp with_args(c, args), do: put_in(c, ["arguments", "arguments"], args)

  defp value(i, line) do
    %{"type" => "call_node", "name" => "[]", "line" => line, "block" => nil, "safe_navigation" => false,
      "receiver" => %{"type" => "local_variable_read_node", "name" => @param, "line" => line},
      "arguments" => %{"type" => "arguments_node", "line" => line, "arguments" => [%{"type" => "integer_node", "value" => i, "line" => line}]}}
  end

  defp kept(n, how, const, parts, cols, vals) do
    l = n["line"]
    body = written(parts, const)

    # (parsed, so its nodes are the parser's own; then filled in)
    [call] =
      "X.__kept_query(#{inspect(Enum.map_join(parts, ".", &elem(&1, 0)) <> "." <> how)}, #{inspect(cols)}, [], #{how}) { |#{@param}| nil }"
      |> RuBEAM.Parser.parse_string!("(kept query)")
      |> get_in(["statements", "body"])
      |> relined(l)

    call
    |> put_in(["receiver"], const)
    |> update_in(["arguments", "arguments"], fn [key, cols, vs, e] -> [key, cols, %{vs | "elements" => vals}, e] end)
    |> put_in(["block", "body", "body"], [body])
  end

  defp through(n, how, r, models, parts, cols, vals) do
    l = n["line"]
    body = written(parts, %{"type" => "local_variable_read_node", "name" => @on, "line" => l})
    key = Enum.map_join(parts, ".", &elem(&1, 0)) <> "." <> how

    [call] =
      "X.__kept_through(#{inspect(key)}, #{inspect(cols)}, [], #{how}, #{if(models, do: inspect(models), else: "nil")}) { |#{@on}, #{@param}| nil }"
      |> RuBEAM.Parser.parse_string!("(kept query)")
      |> get_in(["statements", "body"])
      |> relined(l)

    call
    |> put_in(["receiver"], r)
    |> update_in(["arguments", "arguments"], fn [key, cols, vs | rest] -> [key, cols, %{vs | "elements" => vals} | rest] end)
    |> put_in(["block", "body", "body"], [body])
  end

  defp written(parts, on) do
    Enum.reduce(parts, on, fn
      {_, %{"__where" => where} = c}, r -> %{Map.delete(c, "__where") | "receiver" => %{where | "receiver" => r}}
      {_, c}, r -> %{c | "receiver" => r}
    end)
  end

  defp relined(%{} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, relined(v, l)} end)
  defp relined(list, l) when is_list(list), do: Enum.map(list, &relined(&1, l))
  defp relined(x, _), do: x
end
