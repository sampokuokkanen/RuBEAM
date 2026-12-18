defmodule Corundum.Compiler.IvarTypes do
  @moduledoc ~S"""
  What classes an instance variable can hold.

  Every write to `@x` (in a method, a block, a class body, or through
  `instance_variable_set(:@x, …)`) is typed and belongs to the class whose code
  makes it. A read of `@x` in class K sees the writes of K's ancestors and
  descendants: a subclass's methods run on instances of K's subclasses, K's on
  its subclasses'. Module methods are copied into each class that includes them
  (Namespaces), so their writes are the includers'. `@symbols_set = Set.new`
  and `@symbols_set = @symbols_set.dup` in Mime::Mimes make it a Set there, for
  all that other classes keep other things in their own `@symbols_set`.

  Writes through another object (`obj.instance_variable_set(:@x, v)`,
  `obj.with(x: v)`, `@x = v` in an `instance_eval` block) belong to every class.
  A read may also see nil (before the first write), which the user of a type
  adds.

  An ivar is untyped where any write it can see is of an unknown type, where Ruby
  code never writes it (native code may), where an attr_writer/attr_accessor can
  set it, and anywhere a string eval'd at run time mentions it. A write through a
  name computed at run time (`instance_variable_set("@#{n}", v)`), or by a module
  included at run time, can't be seen here: code using a type guards on it and
  raises when a call it took for a read changed its receiver
  (Compiler.c_typed_ivar_call), so a wrong guess is loud, not silent.

  Types are sets of class names (`"Set"`, `"String"`, `"NilClass"`…) or :any.
  """

  @literal %{
    "string_node" => "String",
    "interpolated_string_node" => "String",
    "x_string_node" => "String",
    "array_node" => "Array",
    "hash_node" => "Hash",
    "integer_node" => "Integer",
    "float_node" => "Float",
    "symbol_node" => "Symbol",
    "interpolated_symbol_node" => "Symbol",
    "true_node" => "TrueClass",
    "false_node" => "FalseClass",
    "nil_node" => "NilClass",
    "regular_expression_node" => "Regexp",
    "interpolated_regular_expression_node" => "Regexp",
    "range_node" => "Range",
    "lambda_node" => "Proc"
  }

  # `X.new` of these builds a value of the class itself
  @builtin_new ~w(Hash Array String Object)
  @same ~w(dup clone freeze itself)
  @evals ~w(class_eval module_eval instance_eval class_exec module_exec instance_exec eval)
  # blocks run with another object as self
  @other_self ~w(instance_eval instance_exec)

  # what core methods return, by the receiver's class (where the program doesn't
  # define its own method of the name)
  @results %{
    "Hash" => %{
      "Hash" => ~w(merge reject select filter transform_values transform_keys except slice compact to_h invert compare_by_identity),
      "Array" => ~w(keys values map flat_map to_a sort_by zip collect filter_map),
      "Integer" => ~w(size length count)
    },
    "Array" => %{
      "Array" => ~w(map collect select filter reject compact flatten uniq sort sort_by reverse + - & | to_a zip filter_map flat_map rotate),
      "Hash" => ~w(to_h group_by index_by tally),
      "String" => ~w(join pack),
      "Integer" => ~w(size length count)
    },
    "String" => %{
      "String" => ~w(+ * strip lstrip rstrip downcase upcase capitalize sub gsub tr squeeze chomp to_s b scrub),
      "Array" => ~w(split bytes chars lines),
      "Symbol" => ~w(to_sym intern),
      "Integer" => ~w(size length bytesize to_i ord)
    }
  }

  @doc """
  The typing of a program, for `type_of/3`. `classes` is the compiler's class
  table.
  """
  def infer(stmts, classes) do
    known = Process.get({Corundum.Compiler.Namespaces, :known}, MapSet.new())
    aliases = Process.get({Corundum.Compiler, :class_aliases}, %{})
    families = families(classes)
    env = %{classes: classes, known: known, aliases: aliases, families: families}

    {writes, poison} = Enum.reduce(stmts, {[], MapSet.new()}, &walk(&1, {[], "Object"}, &2))
    cells = fix(writes, %{}, env, 0)

    # CORUNDUM_DEBUG_IVAR=@a,@b: each write of those, and what it was typed as
    if dbg = System.get_env("CORUNDUM_DEBUG_IVAR") do
      wanted = String.split(dbg, ",")

      for {owner, n, rhs, lex} <- writes, n in wanted do
        t = rtype(rhs, lex, owner, cells, env)
        line = with {:expr, %{"line" => l}} <- rhs, do: inspect(Corundum.Loader.decode_line(l)), else: (_ -> "")
        IO.puts(:stderr, "[ivar] #{n} in #{inspect(owner)} #{line} #{show(t)}#{if MapSet.member?(poison, n), do: " (eval'd source names it)", else: ""}")
      end
    end

    %{cells: cells, poison: poison, families: families}
  end

  defp show(:any), do: "any"
  defp show(t), do: Enum.join(t, "|")

  @doc "What `@name` holds in methods of class `k` (a MapSet of class names, nil added), or nil when it isn't known"
  def type_of(%{poison: poison} = t, k, name) do
    if MapSet.member?(poison, name) do
      nil
    else
      case read_type(k, name, t.cells, t) do
        :any -> nil
        s -> if MapSet.size(s) == 0, do: nil, else: MapSet.put(s, "NilClass")
      end
    end
  end

  # every class whose code can run on an instance of `k`: its ancestors and
  # its descendants
  defp families(classes) do
    chains = Map.new(classes, fn {k, _} -> {k, chain_names(k, classes)} end)

    desc =
      for {d, ch} <- chains, a <- ch, reduce: %{} do
        acc -> Map.update(acc, a, [d], &[d | &1])
      end

    Map.new(chains, fn {k, ch} -> {k, Enum.uniq(ch ++ Map.get(desc, k, []))} end)
  end

  defp chain_names(nil, _), do: []

  defp chain_names(k, classes) do
    case classes[k] do
      nil -> []
      info -> [k | chain_names(info.sup, classes)]
    end
  end

  defp read_type(:global, _, _, _), do: :any

  defp read_type(k, name, cells, env) do
    fam = Map.get(env.families, k, [k])

    Enum.reduce([:global | fam], MapSet.new(), fn c, acc ->
      case cells do
        %{^c => %{^name => t}} -> join(acc, t)
        _ -> acc
      end
    end)
  end

  defp fix(writes, cells, env, n) do
    new =
      Enum.reduce(writes, %{}, fn {owner, name, rhs, lex}, acc ->
        t = rtype(rhs, lex, owner, cells, env)
        Map.update(acc, owner, %{name => t}, &Map.update(&1, name, t, fn old -> join(old, t) end))
      end)

    cond do
      new == cells -> new
      n > 12 -> Map.new(new, fn {o, m} -> {o, Map.new(m, fn {k, _} -> {k, :any} end)} end)
      true -> fix(writes, new, env, n + 1)
    end
  end

  defp rtype(:any, _, _, _, _), do: :any
  defp rtype({:expr, node}, lex, owner, cells, env), do: ety(node, {lex, owner}, cells, env)
  defp rtype({:class, c}, _, _, _, _), do: MapSet.new([c])

  def join(:any, _), do: :any
  def join(_, :any), do: :any
  def join(a, b), do: MapSet.union(a, b)

  # --- the type of an expression -----------------------------------------------
  # (scope: {lexical constant scopes, the class whose code it is})

  defp ety(nil, _, _, _), do: :any
  defp ety(%{"type" => t}, _, _, _) when is_map_key(@literal, t), do: MapSet.new([@literal[t]])

  defp ety(%{"type" => "instance_variable_read_node", "name" => n}, {_, owner}, cells, env) do
    case read_type(owner, n, cells, env) do
      :any -> :any
      t -> MapSet.put(t, "NilClass")
    end
  end

  defp ety(%{"type" => t, "left" => l, "right" => r}, scope, cells, env) when t in ["or_node", "and_node"],
    do: join(ety(l, scope, cells, env), ety(r, scope, cells, env))

  defp ety(%{"type" => t} = n, scope, cells, env) when t in ["if_node", "unless_node"] do
    a = last_type(n["statements"], scope, cells, env)
    b = last_type(n["subsequent"] || n["else_clause"], scope, cells, env)
    join(a, b)
  end

  defp ety(%{"type" => "else_node", "statements" => s}, scope, cells, env), do: last_type(s, scope, cells, env)
  defp ety(%{"type" => "parentheses_node", "body" => b}, scope, cells, env), do: last_type(b, scope, cells, env)

  # `Set.new(...)`, `Hash.new { … }`: an instance of the class itself, unless
  # the class has a `new` of its own
  defp ety(%{"type" => "call_node", "name" => "new", "receiver" => %{"type" => rt} = r}, {lex, _}, _, env)
       when rt in ["constant_read_node", "constant_path_node"] do
    case resolve(r, lex, env) do
      nil -> :any
      c -> if own_new?(c, env), do: :any, else: MapSet.new([c])
    end
  end

  defp ety(%{"type" => "call_node", "name" => m, "receiver" => r, "arguments" => nil, "block" => nil}, scope, cells, env)
       when m in @same and r != nil do
    case ety(r, scope, cells, env) do
      :any -> :any
      t -> t |> Enum.map(&same_type(&1, m, cells, env)) |> Enum.reduce(MapSet.new(), &join/2)
    end
  end

  # `@hash.merge(x)`, `@names.map { … }`: a core method's result, by the class
  # of what it's called on (nil raises; it holds no value)
  defp ety(%{"type" => "call_node", "name" => m, "receiver" => r}, scope, cells, env) when r != nil do
    case ety(r, scope, cells, env) do
      :any ->
        :any

      t ->
        t
        |> MapSet.delete("NilClass")
        |> Enum.reduce_while(MapSet.new(), fn c, acc ->
          case core_result(c, m, env) do
            nil -> {:halt, :any}
            rc -> {:cont, MapSet.put(acc, rc)}
          end
        end)
        # (none left: the receiver has no type yet in this round, or holds
        # only nil, so the call has no value either)
        |> case do
          :any -> :any
          s -> s
        end
    end
  end

  defp ety(_, _, _, _), do: :any

  defp core_result(c, m, env) do
    with %{} = by <- @results[c],
         false <- user_method?(c, m, env) do
      Enum.find_value(by, fn {rc, ms} -> if m in ms, do: rc end)
    else
      _ -> nil
    end
  end

  defp user_method?(c, m, env),
    do: Enum.any?(chain(c, env) ++ Enum.flat_map(["Enumerable", "Comparable"], &List.wrap(env.classes[&1])), &Map.has_key?(&1.methods, m))

  defp last_type(nil, _, _, _), do: MapSet.new(["NilClass"])
  defp last_type(%{"type" => "statements_node", "body" => []}, _, _, _), do: MapSet.new(["NilClass"])
  defp last_type(%{"type" => "statements_node", "body" => b}, scope, cells, env), do: ety(List.last(b), scope, cells, env)
  defp last_type(n, scope, cells, env), do: ety(n, scope, cells, env)

  # the class a constant names, resolved in the lexical scopes like Ruby; nil
  # when it isn't a class the program or the core defines
  defp resolve(node, lex, env) do
    case Corundum.Compiler.Namespaces.path_name(node) do
      nil ->
        nil

      "::" <> name ->
        class_named(name, env)

      name ->
        Enum.find_value(lex ++ [nil], fn
          nil ->
            class_named(name, env)

          cref ->
            full = cref <> "::" <> name

            cond do
              Map.has_key?(env.classes, full) -> full
              Map.has_key?(env.aliases, full) -> env.aliases[full]
              # some other constant of that name shadows the outer one
              MapSet.member?(env.known, full) -> :shadowed
              true -> nil
            end
        end)
        |> case do
          :shadowed -> nil
          c -> c
        end
    end
  end

  defp class_named(name, env) do
    cond do
      Map.has_key?(env.classes, name) -> name
      Map.has_key?(env.aliases, name) -> env.aliases[name]
      name in @builtin_new -> name
      true -> nil
    end
  end

  defp chain(c, env) do
    case env.classes[c] do
      nil -> []
      info -> [info | chain(info.sup, env)]
    end
  end

  defp own_new?(c, env) do
    Enum.any?(chain(c, env), &(Map.has_key?(&1.smethods, "new") and &1.name not in @builtin_new)) or
      match?(%{module?: true}, env.classes[c])
  end

  # `x.dup` of a class with a `dup` of its own (`def dup = Set.new(@hash.keys)`,
  # `def freeze = self`): what that method returns
  defp same_type(c, m, cells, env) do
    case Enum.find(chain(c, env), &Map.has_key?(&1.methods, m)) do
      nil ->
        MapSet.new([c])

      info ->
        case info.methods[m] do
          %{"type" => "def_node", "body" => body} ->
            case last(body) do
              %{"type" => "self_node"} -> MapSet.new([c])
              nil -> :any
              e -> ety(e, {info.lex, info.name}, cells, env)
            end

          _ ->
            :any
        end
    end
  end

  defp last(%{"type" => t, "body" => [_ | _] = b}) when t in ["statements_node", "begin_node"], do: List.last(b)
  defp last(%{"type" => "statements_node"}), do: nil
  defp last(%{"type" => "begin_node"}), do: nil
  defp last(%{"type" => _} = e), do: e
  defp last(_), do: nil

  # --- writes ------------------------------------------------------------------
  # {[{owner, name, rhs, lex}], names eval'd source mentions}; scope is
  # {lex, owner}, the owner :global where self may be any object

  defp walk(%{"type" => "class_node"} = n, _scope, acc), do: children(n, {n["__lex"] || [n["name"]], n["name"]}, acc)

  defp walk(%{"type" => t, "name" => name, "value" => v} = n, scope, acc)
       when t in ["instance_variable_write_node", "instance_variable_or_write_node", "instance_variable_and_write_node"],
       do: children(n, scope, write(acc, scope, name, {:expr, v}))

  defp walk(%{"type" => t, "name" => name} = n, scope, acc)
       when t in ["instance_variable_operator_write_node", "instance_variable_target_node"],
       do: children(n, scope, write(acc, scope, name, :any))

  defp walk(%{"type" => "call_node", "name" => "instance_variable_set", "arguments" => %{"arguments" => [k, v]}} = n, scope, acc) do
    acc =
      case k do
        %{"type" => t, "unescaped" => "@" <> _ = name} when t in ["symbol_node", "string_node"] ->
          write(acc, on(n, scope), name, {:expr, v})

        _ ->
          acc
      end

    children(n, scope, acc)
  end

  defp walk(%{"type" => "call_node", "name" => "remove_instance_variable", "arguments" => %{"arguments" => [k]}} = n, scope, acc) do
    acc =
      case k do
        %{"type" => t, "unescaped" => "@" <> _ = name} when t in ["symbol_node", "string_node"] ->
          write(acc, on(n, scope), name, {:class, "NilClass"})

        _ ->
          acc
      end

    children(n, scope, acc)
  end

  # attr_writer/attr_accessor: the setter takes any value
  defp walk(%{"type" => "call_node", "name" => m, "arguments" => %{"arguments" => args}} = n, scope, acc)
       when m in ["attr_writer", "attr_accessor"] do
    acc = for %{"type" => t, "unescaped" => a} <- args, t in ["symbol_node", "string_node"], reduce: acc, do: (acc -> write(acc, scope, "@" <> a, :any))
    children(n, scope, acc)
  end

  # `obj.with(name: v)`: a copy with those ivars set
  defp walk(%{"type" => "call_node", "name" => "with", "arguments" => %{"arguments" => args}} = n, scope, acc) do
    acc =
      for %{"type" => "keyword_hash_node", "elements" => els} <- args,
          %{"key" => %{"type" => "symbol_node", "unescaped" => k}} <- els,
          reduce: acc,
          do: (a -> write(a, on(n, scope), "@" <> k, :any))

    children(n, scope, acc)
  end

  # ivars named in source text eval'd at run time; blocks run with another self
  defp walk(%{"type" => "call_node", "name" => m} = n, {lex, _} = scope, {w, p}) when m in @evals do
    p = n |> strings() |> Enum.flat_map(&Regex.scan(~r/@[A-Za-z_]\w*/, &1)) |> Enum.reduce(p, fn [x], p -> MapSet.put(p, x) end)
    {w, p} = children(Map.delete(n, "block"), scope, {w, p})
    walk(n["block"], if(m in @other_self, do: {lex, :global}, else: scope), {w, p})
  end

  defp walk(%{"type" => _} = n, scope, acc), do: children(n, scope, acc)
  defp walk(list, scope, acc) when is_list(list), do: Enum.reduce(list, acc, &walk(&1, scope, &2))
  defp walk(_, _, acc), do: acc

  defp children(n, scope, acc) do
    Enum.reduce(n, acc, fn
      {_k, %{"type" => _} = c}, acc -> walk(c, scope, acc)
      {_k, l}, acc when is_list(l) -> walk(l, scope, acc)
      _, acc -> acc
    end)
  end

  # a write through a receiver: self's own, or any object's
  defp on(%{"receiver" => r}, scope) when r == nil or :erlang.map_get("type", r) == "self_node", do: scope
  defp on(_, {lex, _}), do: {lex, :global}

  defp write({w, p}, {lex, owner}, name, rhs), do: {[{owner, name, rhs, lex} | w], p}

  defp strings(%{"type" => t, "unescaped" => s}) when t in ["string_node", "x_string_node"] and is_binary(s), do: [s]
  defp strings(%{} = n), do: n |> Map.values() |> Enum.flat_map(&strings/1)
  defp strings(l) when is_list(l), do: Enum.flat_map(l, &strings/1)
  defp strings(_), do: []
end
