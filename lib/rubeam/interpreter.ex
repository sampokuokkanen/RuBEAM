defmodule RuBEAM.Interpreter do
  require RuBEAM.PD, as: PD
  @moduledoc """
  Tree-walking evaluator over Prism's AST.

  `ev(node, env) :: {value, env}` — the environment is threaded, never mutated.
  Locals can be *rebound* in their own scope (like Elixir), but blocks see a
  frozen snapshot of the scope they were created in.
  """
  @adds RuBEAM.Mutation.adds()
  alias RuBEAM.{Env, Obj, Proc, Method, RubyError, Builtins, Values, MethodCache}

  @mutators ~w(compare_by_identity instance_variable_set remove_instance_variable << push append unshift prepend concat []= pop shift delete delete_at clear store update replace fill delete_if keep_if)
  @not_setters ~w(== != <= >= === =~ !)
  @class_macros ~w(attr_reader attr_accessor attr_writer private public protected include alias_method)

  def new_env do
    %Env{
      program: %{classes: Values.base_classes(), consts: %{}},
      self: %Obj{class: "Object"},
      frame: make_ref()
    }
  end

  def run(ast, env \\ new_env()) do
    RuBEAM.Mutation.put(RuBEAM.Mutation.analyze([ast]))
    ev(ast, env)
  end

  # ===================================================================
  # Evaluation
  # ===================================================================

  def ev(nil, env), do: {nil, env}
  def ev(%{"type" => t} = n, env), do: node(t, n, env)

  # --- structure & literals -------------------------------------------
  defp node("program_node", n, env), do: ev(n["statements"], env)

  defp node("statements_node", %{"body" => body}, env) do
    Enum.reduce(body, {nil, env}, fn stmt, {_, env} ->
      PD.put(:rubeam_line, stmt["line"])
      {v, env} = ev(stmt, env)
      for slot <- env.ens, do: PD.put(slot, env)
      {v, env}
    end)
  end

  defp node("parentheses_node", n, env), do: ev(n["body"], env)
  defp node("implicit_node", n, env), do: ev(n["value"], env)
  defp node("integer_node", n, env), do: {n["value"], env}
  defp node("float_node", n, env), do: {n["value"], env}
  defp node("string_node", n, env), do: {n["unescaped"], env}
  defp node("symbol_node", n, env), do: {{:sym, n["unescaped"]}, env}
  defp node("true_node", _, env), do: {true, env}
  defp node("false_node", _, env), do: {false, env}
  defp node("nil_node", _, env), do: {nil, env}
  defp node("self_node", _, env), do: {env.self, env}
  defp node("embedded_statements_node", n, env), do: ev(n["statements"], env)
  defp node("embedded_variable_node", n, env), do: ev(n["variable"], env)
  defp node("else_node", n, env), do: ev(n["statements"], env)
  defp node("ensure_node", n, env), do: ev(n["statements"], env)

  defp node(t, n, env) when t in ["interpolated_string_node", "interpolated_symbol_node"] do
    {parts, env} = map_ev(n["parts"], env)
    s = Enum.map_join(parts, &to_s(&1, env))
    {if(t == "interpolated_symbol_node", do: {:sym, s}, else: s), env}
  end

  defp node("array_node", n, env) do
    {items, env} =
      Enum.reduce(n["elements"], {[], env}, fn
        %{"type" => "splat_node", "expression" => e}, {acc, env} ->
          {v, env} = ev(e, env)
          {Enum.reverse(splat(v, env), acc), env}

        e, {acc, env} ->
          {v, env} = ev(e, env)
          {[v | acc], env}
      end)

    {Enum.reverse(items), env}
  end

  defp node(t, n, env) when t in ["hash_node", "keyword_hash_node"] do
    {pairs, env} = hash_pairs(n, env)
    {Values.mh({:hash, pairs}), env}
  end

  defp node("range_node", n, env) do
    {l, env} = ev(n["left"], env)
    {r, env} = ev(n["right"], env)
    {{:range, l, r, n["exclude_end"] == true}, env}
  end

  # --- variables ---------------------------------------------------------
  defp node("local_variable_read_node", %{"name" => name}, env), do: {fetch_local(env, name), env}
  defp node("it_local_variable_read_node", _, env), do: {fetch_local(env, "it"), env}

  defp node("local_variable_write_node", %{"name" => name, "value" => v}, env) do
    {val, env} = ev(v, env)
    {val, assign(env, name, val)}
  end

  defp node("local_variable_operator_write_node", n, env) do
    cur = fetch_local(env, n["name"])
    {rhs, env} = ev(n["value"], env)
    val = call(cur, n["binary_operator"], [rhs], nil, nil, env)
    {val, assign(env, n["name"], val)}
  end

  defp node("local_variable_or_write_node", n, env) do
    cur = Map.get(env.locals, n["name"])

    if Values.truthy(cur) do
      {cur, env}
    else
      {val, env} = ev(n["value"], env)
      {val, assign(env, n["name"], val)}
    end
  end

  defp node("local_variable_and_write_node", n, env) do
    cur = fetch_local(env, n["name"])

    if Values.truthy(cur) do
      {val, env} = ev(n["value"], env)
      {val, assign(env, n["name"], val)}
    else
      {cur, env}
    end
  end

  defp node("multi_write_node", n, env) do
    {v, env} = ev(n["value"], env)
    lefts = n["lefts"]

    vals =
      case n do
        %{"after_rest" => k} -> RuBEAM.Values.mlhs_order(v, length(lefts) - k, k)
        _ -> if is_list(v), do: v, else: [v]
      end

    {heads, tail} = Enum.split(vals, length(lefts))
    heads = heads ++ List.duplicate(nil, length(lefts) - length(heads))

    env =
      Enum.zip(lefts, heads)
      |> Enum.reduce(env, fn {target, val}, env -> assign_target(target, val, env) end)

    env =
      case n["rest"] do
        %{"type" => "splat_node", "expression" => t} when t != nil -> assign_target(t, tail, env)
        _ -> env
      end

    {v, env}
  end

  defp node("instance_variable_read_node", %{"name" => name}, env) do
    case env.self do
      %Obj{ivars: iv} -> {Map.get(iv, String.to_atom(name)), env}
      _ -> {nil, env}
    end
  end

  defp node("instance_variable_write_node", n, env) do
    {v, env} = ev(n["value"], env)
    {v, set_ivar(env, n["name"], v)}
  end

  defp node("instance_variable_operator_write_node", n, env) do
    {cur, env} = node("instance_variable_read_node", n, env)
    {rhs, env} = ev(n["value"], env)
    val = call(cur, n["binary_operator"], [rhs], nil, nil, env)
    {val, set_ivar(env, n["name"], val)}
  end

  defp node("instance_variable_or_write_node", n, env) do
    {cur, env} = node("instance_variable_read_node", n, env)

    cond do
      Values.truthy(cur) -> {cur, env}
      # memoization outside initialize reads through without storing
      not (env.init? or env.mut?) -> ev(n["value"], env)
      true -> (fn {val, env} -> {val, set_ivar(env, n["name"], val)} end).(ev(n["value"], env))
    end
  end

  # --- constants ---------------------------------------------------------
  defp node("constant_read_node", %{"name" => "ENV"}, env) do
    if Map.has_key?(env.program.consts || %{}, "ENV"), do: {const(env, "ENV"), env}, else: {RuBEAM.Runtime.os_env(), env}
  end

  defp node("constant_read_node", %{"name" => "ARGV"}, env) do
    if Map.has_key?(env.program.consts || %{}, "ARGV"), do: {const(env, "ARGV"), env}, else: {RuBEAM.Runtime.argv(), env}
  end

  defp node("constant_read_node", %{"name" => name}, env), do: {const(env, name), env}

  defp node("constant_write_node", %{"name" => name, "value" => v}, env) do
    if env.ctx, do: RubyError.raise!("NameError", "dynamic constant assignment (#{name})")

    if Map.has_key?(env.program.consts, name) or Map.has_key?(env.program.classes, name) do
      RubyError.raise!("ImmutableError", "constant #{name} is already defined; constants can't be reassigned")
    end

    {val, env} = ev(v, env)
    {val, put_in(env.program.consts[name], val)}
  end

  defp node("constant_path_node", n, env) do
    case {n["parent"], n["name"]} do
      {%{"name" => "Math"}, "PI"} -> {:math.pi(), env}
      {%{"name" => "Math"}, "E"} -> {:math.exp(1), env}
      {%{"name" => "Process"}, "CLOCK_MONOTONIC"} -> {{:sym, "CLOCK_MONOTONIC"}, env}
      {%{"name" => "Encoding"}, enc} -> {RuBEAM.Encoding.constant(enc), env}
      {nil, name} -> {const(env, name), env}
      {_, name} -> RubyError.raise!("NotImplementedError", "namespaced constants (::#{name}) aren't supported")
    end
  end

  # --- control flow -----------------------------------------------------
  defp node("if_node", n, env) do
    {c, env} = ev(n["predicate"], env)
    if Values.truthy(c), do: ev(n["statements"], env), else: ev(n["subsequent"], env)
  end

  defp node("unless_node", n, env) do
    {c, env} = ev(n["predicate"], env)
    if Values.truthy(c), do: ev(n["else_clause"], env), else: ev(n["statements"], env)
  end

  defp node("and_node", n, env) do
    {l, env} = ev(n["left"], env)
    if Values.truthy(l), do: ev(n["right"], env), else: {l, env}
  end

  defp node("or_node", n, env) do
    {l, env} = ev(n["left"], env)
    if Values.truthy(l), do: {l, env}, else: ev(n["right"], env)
  end

  defp node("while_node", n, env), do: run_loop(n["predicate"], n["statements"], env, true)
  defp node("until_node", n, env), do: run_loop(n["predicate"], n["statements"], env, false)

  # `for x in xs` has no block scope, so the body may rebind outer locals.
  defp node("for_node", n, env) do
    {coll, env} = ev(n["collection"], env)
    tag = make_ref()
    old = env.break_tag

    {v, env} =
      Enum.reduce_while(Values.to_list(coll), {coll, %{env | break_tag: tag}}, fn x, {_, env} ->
        env = assign_target(n["index"], x, env)

        try do
          {_, env} = ev(n["statements"], env)
          {:cont, {coll, env}}
        catch
          :throw, {:rubeam_break, ^tag, v, e} -> {:halt, {v, e}}
          :throw, {:rubeam_next, _v, e} -> {:cont, {coll, e}}
        end
      end)

    {v, %{env | break_tag: old}}
  end

  defp node("case_node", n, env) do
    {subject, env} =
      case n["predicate"] do
        nil -> {:__no_subject__, env}
        p -> ev(p, env)
      end

    match_when(n["conditions"], subject, n["else_clause"], env)
  end

  defp node("return_node", n, env) do
    {v, env} = args_value(n["arguments"], env)
    throw({:rubeam_return, env.frame, v, env})
  end

  defp node("next_node", n, env) do
    {v, env} = args_value(n["arguments"], env)
    throw({:rubeam_next, v, env})
  end

  defp node("break_node", n, env) do
    {v, env} = args_value(n["arguments"], env)
    throw({:rubeam_break, env.break_tag, v, env})
  end

  defp node("begin_node", n, env) do
    body = fn env ->
      if n["rescue_clause"] do
        # the env after each statement: what the rescue clause sees (as in
        # Ruby, assignments before the raise stay)
        slot = make_ref()

        try do
          stmts = (n["statements"] && n["statements"]["body"]) || []

          {v, env2} =
            Enum.reduce(stmts, {nil, %{env | ens: [slot | env.ens]}}, fn st, {_, env} ->
              {v, env} = ev(st, env)
              for slot <- env.ens, do: PD.put(slot, env)
              {v, env}
            end)

          env2 = %{env2 | ens: env.ens}
          PD.delete(slot)
          if n["else_clause"], do: ev(n["else_clause"], env2), else: {v, env2}
        rescue
          e -> rescue_with(n["rescue_clause"], e, __STACKTRACE__, %{(PD.delete(slot) || env) | ens: env.ens})
        end
      else
        ev(n["statements"], env)
      end
    end

    if n["ensure_clause"] do
      # the clause sees the variables as the body left them, however it ended
      slot = make_ref()
      outer = env.ens

      {res, env} =
        try do
          {v, env} = body.(%{env | ens: [slot | outer]})
          {{:ok, v}, env}
        catch
          k, r -> {{k, r, __STACKTRACE__}, PD.get(slot, env)}
        end

      PD.delete(slot)
      {_, env} = ev(n["ensure_clause"], %{env | ens: outer})

      case res do
        {:ok, v} -> {v, env}
        {:throw, {tag, f, v, %RuBEAM.Env{}}, st} -> :erlang.raise(:throw, {tag, f, v, env}, st)
        {:throw, {tag, v, %RuBEAM.Env{}}, st} -> :erlang.raise(:throw, {tag, v, env}, st)
        {k, r, st} -> :erlang.raise(k, r, st)
      end
    else
      body.(env)
    end
  end

  defp node("rescue_modifier_node", n, env) do
    try do
      ev(n["expression"], env)
    rescue
      e ->
        if Values.is_a?(to_exception(e), "StandardError", env.program),
          do: ev(n["rescue_expression"], env),
          else: reraise(e, __STACKTRACE__)
    end
  end

  # --- definitions -------------------------------------------------------
  defp node("def_node", n, env) do
    if env.ctx, do: RubyError.raise!("NotImplementedError", "nested def isn't supported")

    {owner, kind, private} =
      case {env.self, n["receiver"]} do
        {{:class, c}, nil} -> {c, :methods, false}
        {{:class, c}, %{"type" => "self_node"}} -> {c, :smethods, false}
        {_, nil} -> {"Object", :methods, true}
        _ -> RubyError.raise!("NotImplementedError", "singleton methods on objects aren't supported")
      end

    RuBEAM.Sealed.check!(if(kind == :methods, do: owner, else: RuBEAM.Runtime.singleton_key(owner)), n["name"])

    m = %Method{
      name: n["name"],
      params: params(n["parameters"]),
      body: n["body"],
      owner: owner,
      private: private
    }

    env =
      update_in(env.program.classes[owner], fn k ->
        Map.update!(k, kind, &Map.put(&1, m.name, m))
      end)

    {{:sym, m.name}, env}
  end

  defp node("class_node", n, env) do
    name = n["name"]

    # reopening adds to the class (methods can't be redefined: see def_node)
    existing = env.program.classes[name]

    superclass =
      case n["superclass"] do
        nil ->
          "Object"

        s ->
          case ev(s, env) do
            {{:class, sc}, _} -> sc
            _ -> RubyError.raise!("TypeError", "superclass must be a Class")
          end
      end

    # (as compiled: `class Scalar < Numeric`, `class BasicSocket < IO` are
    # object classes)
    if Values.builtin?(superclass) and superclass not in ["Object", "Numeric", "IO", "Comparable"] and
         not Values.subclass?(superclass, "Exception", env.program) do
      RubyError.raise!("TypeError", "can't subclass built-in #{superclass}")
    end

    if existing && n["superclass"] && existing.superclass != superclass,
      do: RubyError.raise!("TypeError", "superclass mismatch for class #{name}")

    klass = existing || %RuBEAM.Klass{name: name, superclass: superclass}
    env = put_in(env.program.classes[name], klass)
    cenv = %{env | self: {:class, name}, locals: %{}, captured: MapSet.new()}
    {_, cenv} = ev(n["body"], cenv)
    {nil, %{env | program: cenv.program}}
  end

  defp node("module_node", _n, _env),
    do: RubyError.raise!("NotImplementedError", "modules aren't supported; use classes or top-level methods")

  defp node("lambda_node", n, env),
    do: {%Proc{params: params(n["parameters"]), body: n["body"], env: env, lambda: true}, env}

  # --- calls -----------------------------------------------------------
  defp node("call_node", %{"receiver" => nil, "name" => m} = n, %Env{self: {:class, c}} = env)
       when m in @class_macros do
    {args, _, env} = eval_args(n["arguments"], env)
    names = Enum.map(args, fn {:sym, s} -> s; s when is_binary(s) -> s; other -> other end)

    case m do
      "attr_writer" ->
        RubyError.raise!(
          "ImmutableError",
          "attr_writer can't exist in an immutable world; use attr_accessor for copy-on-write setters"
        )

      "include" ->
        if args == [{:class, "Comparable"}] or args == [],
          do: {nil, env},
          else: RubyError.raise!("NotImplementedError", "only `include Comparable` is supported (it's implied by <=>)")

      # copies the method as it is now (a later redefinition doesn't change it)
      "alias_method" ->
        [new, old] = names
        k = env.program.classes[c]

        case k.methods[old] do
          nil -> RubyError.raise!("NameError", "undefined method '#{old}' for class '#{c}'")
          meth -> {{:sym, new}, update_in(env.program.classes[c].methods, &Map.put(&1, new, %{meth | name: new}))}
        end

      m when m in ["attr_reader", "attr_accessor"] ->
        kind = if m == "attr_reader", do: :reader, else: :accessor
        env = update_in(env.program.classes[c].attrs, &(&1 ++ Enum.map(names, fn nm -> {nm, kind} end)))
        {Enum.map(names, &{:sym, &1}), env}

      _visibility ->
        {nil, env}
    end
  end

  defp node("call_node", %{"name" => m, "receiver" => %{"type" => "call_node", "name" => m2}} = n, env)
       when m in @adds and m2 in @adds and not is_map_key(n, "__plain_chain") do
    case RuBEAM.Mutation.chain_of_adds(n) do
      nil -> node("call_node", Map.put(n, "__plain_chain", true), env)
      rewritten -> ev(rewritten, env)
    end
  end

  defp node("__adds_on", %{"value" => r, "place" => to, "after" => true}, env) do
    {r, env} = ev(r, env)
    {x, env} = ev(to, env)
    {RuBEAM.Runtime.adds_on_still?(r, x), env}
  end

  defp node("__adds_on", %{"value" => r, "place" => to}, env) do
    {r, env} = ev(r, env)
    if RuBEAM.Runtime.adds_to?(r) and kept_place?(to, env), do: ({x, env} = ev(to, env); {r === x, env}), else: {false, env}
  end

  defp node("__adds_kept", %{"value" => r, "changed" => t, "place" => to, "name" => name}, env) do
    {r, env} = ev(r, env)
    {t, env} = ev(t, env)

    cond do
      r === t -> {nil, env}
      kept_place?(to, env) -> {RuBEAM.Runtime.adds_kept!(env, r, elem(ev(to, env), 0), name), env}
      true -> {RuBEAM.Runtime.adds_lost!(r, name), env}
    end
  end

  defp node("call_node", %{"receiver" => %{"type" => "call_node", "name" => "[]"}} = n, env)
       when not is_map_key(n, "__chained") do
    case RuBEAM.Mutation.index_chain(n) do
      nil -> node("call_node", Map.put(n, "__chained", true), env)
      rewritten -> ev(rewritten, env)
    end
  end

  defp node("call_node", n, env) do
    rebinds = if n["receiver"] != nil, do: RuBEAM.Compiler.iter_rebinds(n, MapSet.new(Map.keys(env.locals)))

    cond do
      rebinds != nil and MapSet.size(MapSet.difference(rebinds, env.captured)) > 0 -> iter_loop(n, env)
      match?(%{"type" => "block_node"}, n["block"]) -> with_boxes(env, fn -> plain_or_mutating(n, env) end)
      true -> plain_or_mutating(n, env)
    end
  end


  defp node("index_operator_write_node", n, env) do
    {args, _, env} = eval_args(n["arguments"], env)
    {rhs, env} = ev(n["value"], env)
    {recv, env} = ev(n["receiver"], env)
    cur = call(recv, "[]", args, nil, nil, env)
    val = call(cur, n["binary_operator"], [rhs], nil, nil, env)
    {_, new} = Builtins.mutate(recv, "[]=", args ++ [val], nil, env)
    {val, rebind(n["receiver"], "[]=", new, env)}
  end

  defp node("index_or_write_node", n, env) do
    {args, _, env} = eval_args(n["arguments"], env)
    {recv, env} = ev(n["receiver"], env)
    cur = call(recv, "[]", args, nil, nil, env)

    if Values.truthy(cur) or (not (env.init? or env.mut?) and n["receiver"]["type"] == "instance_variable_read_node") do
      if Values.truthy(cur), do: {cur, env}, else: ev(n["value"], env)
    else
      {val, env} = ev(n["value"], env)
      {_, new} = Builtins.mutate(recv, "[]=", args ++ [val], nil, env)
      {val, rebind(n["receiver"], "[]=", new, env)}
    end
  end

  defp node("call_operator_write_node", n, env) do
    {recv, env} = ev(n["receiver"], env)
    {rhs, env} = ev(n["value"], env)
    cur = call(recv, n["read_name"], [], nil, nil, env)
    val = call(cur, n["binary_operator"], [rhs], nil, nil, env)
    {_, new} = Builtins.mutate(recv, n["write_name"], [val], nil, env)
    {val, rebind(n["receiver"], n["write_name"], new, env)}
  end

  defp node("super_node", n, env) do
    with_boxes(env, fn ->
      {args, kw, env} = eval_args(n["arguments"], env)
      {blk, _, env} = make_block(n["block"], env)
      do_super(args, kw, blk || env.block, env)
    end)
  end

  defp node("forwarding_super_node", n, env) do
    with_boxes(env, fn ->
      {blk, _, env} = make_block(n["block"], env)
      ctx = env.ctx || RubyError.raise!("RuntimeError", "super called outside of method")
      do_super(ctx.args, ctx.kw, blk || ctx.block, env)
    end)
  end

  defp node("yield_node", n, env) do
    {args, kw, env} = eval_args(n["arguments"], env)
    {call_block(env.block, with_kw(args, kw), env), env}
  end

  defp node("regular_expression_node", n, env),
    do: {{:regex, n["unescaped"], String.replace(n["flags_str"] || "", "o", "")}, env}

  defp node("interpolated_regular_expression_node", n, env) do
    {src, env} = node("interpolated_string_node", n, env)
    {{:regex, src, String.replace(n["flags_str"] || "", "o", "")}, env}
  end

  defp node("numbered_reference_read_node", n, env), do: {RuBEAM.Regexp.last_group(n["number"]), env}
  defp node("back_reference_read_node", n, env), do: {RuBEAM.Regexp.last_ref(n["name"]), env}
  defp node("global_variable_read_node", %{"name" => "$~"}, env), do: {RuBEAM.Regexp.last(), env}

  defp node("global_variable_read_node", %{"name" => g}, env) when g in ["$stdout", "$stderr", "$stdin", "$,", "$/", "$;", "$VERBOSE"],
    do: {Values.special_global(g), env}

  defp node("global_variable_write_node", %{"name" => "$VERBOSE", "value" => v}, env) do
    {v, env} = ev(v, env)
    {Values.set_verbose(v), env}
  end

  defp node(t, _n, _env) do
    cond do
      String.contains?(t, "global_variable") ->
        RubyError.raise!("NameError", "global variables don't exist in RuBEAM; pass values explicitly")

      String.contains?(t, "class_variable") ->
        RubyError.raise!("NameError", "class variables don't exist in RuBEAM (they're shared mutable state)")

      true ->
        RubyError.raise!("NotImplementedError", "RuBEAM doesn't support #{t} yet")
    end
  end

  # ===================================================================
  # Variables & rebinding
  # ===================================================================

  defp kept_place?(%{"type" => "call_node", "name" => name, "receiver" => %{"type" => t} = r} = n, env) when t != "self_node" do
    arg = if name == "[]", do: elem(ev(hd(n["arguments"]["arguments"]), env), 0), else: []
    kept_place?(r, env) and RuBEAM.Runtime.keeps?(env, elem(ev(r, env), 0), name, arg)
  end

  defp kept_place?(_, _), do: true

  # The parser only emits local reads for names it has seen assigned, so a
  # missing binding means "declared but not yet assigned" — nil, as in Ruby.
  defp fetch_local(env, name), do: Map.get(env.locals, name)

  @doc "Rebind a local. Rebinding a variable captured from an enclosing scope is an error."
  def assign(env, name, v) do
    live? = env.box != nil and PD.get({:rubeam_box, env.box}) != nil

    if MapSet.member?(env.captured, name) and live? do
      box_write(env, name, v)
    else
      assign_local(env, name, v)
    end
  end

  defp assign_local(env, name, v) do
    if MapSet.member?(env.captured, name) do
      RubyError.raise!(
        "ImmutableError",
        "can't reassign '#{name}' inside a block: blocks capture values, not variables. " <>
          "Return a value instead (map / reduce / sum / tally / group_by)"
      )
    end

    %{env | locals: Map.put(env.locals, name, v)}
  end

  defp put_local(env, name, v), do: %{env | locals: Map.put(env.locals, name, v)}

  defp assign_target(%{"type" => "local_variable_target_node", "name" => name}, v, env),
    do: assign(env, name, v)

  defp assign_target(%{"type" => "instance_variable_target_node", "name" => name}, v, env),
    do: set_ivar(env, name, v)

  defp assign_target(%{"type" => t}, _, _),
    do: RubyError.raise!("NotImplementedError", "can't destructure into #{t}")

  def set_ivar(%Env{self: %Obj{} = o} = env, name, v) when env.init? or env.mut?,
    do: %{env | self: %{o | ivars: Map.put(o.ivars, String.to_atom(name), v)}}

  # in a block of a mutating method: self is boxed like a captured variable
  def set_ivar(%Env{self: %Obj{} = o, box: box} = env, name, v) when box != nil and is_map_key(env.locals, "__box_self__"),
    do: box_write(env, :__self__, %{o | ivars: Map.put(o.ivars, String.to_atom(name), v)})

  def set_ivar(_env, name, _v) do
    attr = String.trim_leading(name, "@")

    RubyError.raise!(
      "ImmutableError",
      "can't assign #{name} here: a block holds a copy of self, so there's no variable to rebind. " <>
        "Mutate in a method body, or return a copy with `with(#{attr}: ...)`"
    )
  end

  defp mutator?(name) do
    name in @mutators or
      (String.ends_with?(name, "!") and name not in @not_setters) or
      (String.ends_with?(name, "=") and name not in @not_setters)
  end

  # `b << 3` is sugar for `b = b + [3]` — the *variable* changes, the value never does.
  defp mutating_call(n, env) do
    {recv, env} = ev(n["receiver"], env)
    name = n["name"]

    if user_method(recv, name, env.program, false) do
      finish_call(recv, n, env)
    else
      {args, kw, env} = eval_args(n["arguments"], env)
      {blk, _tag, env} = make_block(n["block"], env)

      case Builtins.mutate(recv, name, with_kw(args, kw), blk, env) do
        :none -> {call(recv, name, args, kw, blk, env), env}
        {ret, new} -> {ret, rebind(n["receiver"], name, new, env)}
      end
    end
  end

  defp rebind(%{"type" => "local_variable_read_node", "name" => var}, _op, new, env),
    do: assign(env, var, new)

  defp rebind(%{"type" => "instance_variable_read_node", "name" => iv}, _op, new, env),
    do: set_ivar(env, iv, new)

  defp rebind(%{"type" => t}, _op, _new, env) when t in ~w(hash_node array_node string_node interpolated_string_node),
    do: env

  defp rebind(r, op, new, env) do
    if RuBEAM.Mutation.fresh_value?(r), do: env, else: rebind_error(r, op, new, env)
  end

  defp rebind_error(_, op, _, _) do
    RubyError.raise!(
      "ImmutableError",
      "can't call '#{op}' on a temporary value: there's no variable to rebind. Assign the result instead"
    )
  end

  # ===================================================================
  # Calls
  # ===================================================================

  # `n.times`/`upto`/`downto`/`each`/`each_with_index` whose literal block rebinds
  # outer locals: the block can't escape, so run it like a loop body in the
  # enclosing scope (same rule as the compiler's c_iter).
  defp iter_loop(n, env) do
    {recv, env} = ev(n["receiver"], env)
    {args, kw, env} = eval_args(n["arguments"], env)
    b = n["block"]
    ps = params(b["parameters"])

    items =
      case {n["name"], recv, args} do
        {"times", r, []} when is_integer(r) -> if r > 0, do: Enum.map(0..(r - 1), &[&1]), else: []
        {"upto", a, [z]} when is_integer(a) and is_integer(z) -> if z >= a, do: Enum.map(a..z, &[&1]), else: []
        {"downto", a, [z]} when is_integer(a) and is_integer(z) -> if a >= z, do: Enum.map(a..z//-1, &[&1]), else: []
        {"each", r, []} when is_list(r) or (is_tuple(r) and elem(r, 0) in [:range, :hash, :dhash]) -> Enum.map(Values.to_list(r), &[&1])
        {"each_with_index", r, []} when is_list(r) or (is_tuple(r) and elem(r, 0) in [:range, :hash, :dhash]) ->
          r |> Values.to_list() |> Enum.with_index() |> Enum.map(fn {x, i} -> [x, i] end)
        {"each_char", r, []} when is_binary(r) -> Enum.map(RuBEAM.Str.chars(r), &[&1])
        {"each_index", r, []} when is_list(r) -> Enum.map(0..(length(r) - 1)//1, &[&1])
        {"reverse_each", r, []} when is_list(r) -> r |> Enum.reverse() |> Enum.map(&[&1])
        {"each_pair", r, []} when is_tuple(r) and elem(r, 0) in [:hash, :dhash] -> Enum.map(Values.to_list(r), &[&1])
        {"each_key", r, []} when is_tuple(r) and elem(r, 0) in [:hash, :dhash] -> Enum.map(Values.to_list(r), &[hd(&1)])
        {"each_value", r, []} when is_tuple(r) and elem(r, 0) in [:hash, :dhash] -> Enum.map(Values.to_list(r), &[List.last(&1)])
        _ -> :fallback
      end

    if items == :fallback do
      # an object with an #each of its own: a call like any other, whose block's
      # writes are merged back after it
      with_boxes(env, fn ->
        {blk, tag, env} = make_block(b, env)
        {with_break(tag, fn -> call(recv, n["name"], args, kw, blk, env) end), env}
      end)
    else
      outer = env.locals
      tag = make_ref()
      old_tag = env.break_tag

      {v, env} =
        Enum.reduce_while(items, {recv, %{env | break_tag: tag}}, fn iargs, {_, env} ->
          benv = bind(ps, iargs, nil, nil, env, :block, "block")

          {res, e} =
            try do
              {_, e} = node_body(b["body"], benv)
              {:cont, e}
            catch
              :throw, {:rubeam_break, ^tag, v, e} -> {{:halt, v}, e}
              :throw, {:rubeam_next, _v, e} -> {:cont, e}
            end

          # block params and block-local variables don't outlive the iteration;
          # outer locals keep their new values, shadowed ones their old values
          shadowed = Map.take(outer, ps.req ++ List.wrap(ps.rest))
          locals = e.locals |> Map.take(Map.keys(outer)) |> Map.merge(shadowed)
          env = %{e | locals: locals}

          case res do
            :cont -> {:cont, {recv, env}}
            {:halt, v} -> {:halt, {v, env}}
          end
        end)

      {v, %{env | break_tag: old_tag}}
    end
  end

  defp plain_or_mutating(n, env) do
    if n["receiver"] != nil and mutator?(n["name"]),
      do: mutating_call(n, env),
      else: plain_call(n, env)
  end

  defp node_body(nil, env), do: {nil, env}
  defp node_body(body, env), do: ev(body, env)

  defp plain_call(n, env) do
    {recv, env} = if n["receiver"], do: ev(n["receiver"], env), else: {:__self__, env}

    if n["safe_navigation"] && recv == nil do
      {nil, env}
    else
      finish_call(recv, n, env)
    end
  end

  defp finish_call(recv, n, env) do
    {args, kw, env} = eval_args(n["arguments"], env)
    {blk, tag, env} = make_block(n["block"], env)

    case RuBEAM.Mutation.lookup(n["name"]) do
      nil -> finish_plain(recv, n, args, kw, blk, tag, env)
      m -> finish_mut(recv, n, m, args, kw, blk, tag, env)
    end
  end

  # Swift-style mutating call (see RuBEAM.Mutation): run the method, then
  # rebind the receiver to the updated self and inout arguments to their final values.
  defp finish_mut(recv, n, m, args, kw, blk, tag, env) do
    self_call? = recv == :__self__
    recv = if self_call?, do: env.self, else: recv
    name = n["name"]

    {v, new, outs} =
      with_break(tag, fn ->
        case user_method(recv, name, env.program, self_call?) do
          %Method{} = meth ->
            {v, menv} = invoke(meth, recv, args, kw, blk, env, false, m.self)
            req = meth.params.req ++ Enum.map(meth.params.opt, &elem(&1, 0))
            {v, menv.self, Enum.map(m.inout, &((p = Enum.at(req, &1)) && Map.get(menv.locals, p)))}

          _ ->
            v = if self_call?, do: call_self(name, args, kw, blk, env), else: call(recv, name, args, kw, blk, env)
            {v, recv, Enum.map(m.inout, &RuBEAM.Runtime.list_at(args, &1))}
        end
      end)

    env =
      if m.self and new !== recv do
        case n["receiver"] do
          r when r == nil or :erlang.map_get("type", r) == "self_node" ->
            if env.init? or env.mut?, do: %{env | self: new}, else: env

          %{"type" => t} = r when t in ["local_variable_read_node", "instance_variable_read_node"] ->
            rebind(r, name, new, env)

          _ ->
            env
        end
      else
        env
      end

    env =
      m.inout
      |> Enum.zip(outs)
      |> Enum.reduce(env, fn {pos, val}, env ->
        case RuBEAM.Mutation.arg_at(n, pos) do
          %{"type" => t} = a when t in ["local_variable_read_node", "instance_variable_read_node"] ->
            if val === arg_value(a, env), do: env, else: rebind(a, name, val, env)

          _ ->
            env
        end
      end)

    {v, env}
  end

  defp arg_value(%{"type" => "local_variable_read_node", "name" => l}, env), do: Map.get(env.locals, l)
  defp arg_value(%{"type" => "instance_variable_read_node", "name" => iv}, %Env{self: %Obj{ivars: ivs}}), do: Map.get(ivs, String.to_atom(iv))
  defp arg_value(_, _), do: nil

  defp finish_plain(recv, n, args, kw, blk, tag, env) do

    v =
      with_break(tag, fn ->
        if recv == :__self__,
          do: call_self(n["name"], args, kw, blk, env),
          else: call(recv, n["name"], args, kw, blk, env)
      end)

    {v, env}
  end

  defp with_break(nil, f), do: f.()

  defp with_break(tag, f) do
    try do
      f.()
    catch
      :throw, {:rubeam_break, ^tag, v, _env} -> v
    end
  end

  defp hash_pairs(n, env) do
    Enum.reduce(n["elements"], {[], env}, fn
      %{"type" => "assoc_node", "key" => k, "value" => v}, {acc, env} ->
        {kv, env} = ev(k, env)
        {vv, env} = ev(v, env)
        {Values.h_put(acc, kv, vv), env}

      %{"type" => "assoc_splat_node", "value" => v}, {acc, env} ->
        {h, env} = ev(v, env)
        other = RuBEAM.Runtime.hash_merge(env, [], h)
        {Enum.reduce(other, acc, fn {k, v}, a -> Values.h_put(a, k, v) end), env}
    end)
  end

  defp eval_args(nil, env), do: {[], nil, env}

  defp eval_args(%{"arguments" => list}, env) do
    {pos, kw, env} =
      Enum.reduce(list, {[], nil, env}, fn
        %{"type" => "keyword_hash_node"} = kh, {pos, _kw, env} ->
          {pairs, env} = hash_pairs(kh, env)
          {pos, pairs, env}

        %{"type" => "splat_node", "expression" => e}, {pos, kw, env} ->
          {v, env} = ev(e, env)
          {Enum.reverse(splat(v, env), pos), kw, env}

        a, {pos, kw, env} ->
          {v, env} = ev(a, env)
          {[v | pos], kw, env}
      end)

    {pos, kw} = as_left(list, Enum.reverse(pos), kw, env)
    {pos, kw, env}
  end

  # `f(io, io.next)`: the first argument is the object as the later ones left it
  # (Compiler.changes_earlier?)
  defp as_left([_] = list, pos, kw, _) when kw == nil or list == [], do: {pos, kw}

  defp as_left(list, pos, kw, env) do
    if Enum.any?(list, &(&1["type"] == "splat_node")) do
      {pos, kw}
    else
      {pos_nodes, kw_nodes} = Enum.split_with(list, &(&1["type"] != "keyword_hash_node"))
      kw_values = for %{"elements" => es} <- kw_nodes, e <- es, do: e["value"]
      nodes = pos_nodes ++ kw_values

      # (`**opts` is any number of pairs)
      if length(pos_nodes) != length(pos) or length(kw_values) != length(kw || []) do
        {pos, kw}
      else
        vs = pos ++ Enum.map(kw || [], &elem(&1, 1))
        vs = left_values(nodes, vs, env)
        {pos, kvs} = Enum.split(vs, length(pos))
        {pos, kw && Enum.zip_with(kw, kvs, fn {k, _}, v -> {k, v} end)}
      end
    end
  end

  defp left_values([%{"type" => t} = a | later], [v | vs], env) when t in ["local_variable_read_node", "instance_variable_read_node", "self_node"] do
    {now, _} = ev(a, env)
    [if(now !== v and RuBEAM.Compiler.changed_not_assigned?(a, later), do: now, else: v) | left_values(later, vs, env)]
  end

  defp left_values([_ | later], [v | vs], env), do: [v | left_values(later, vs, env)]
  defp left_values([], [], _), do: []

  def with_kw(args, nil), do: args
  # `**opts` with nothing in it passes nothing (as in Ruby)
  def with_kw(args, []), do: args
  def with_kw(args, kw), do: args ++ [Values.mh({:hash, kw})]

  defp make_block(nil, env), do: {nil, nil, env}

  # A call's literal block may rebind the caller's variables (and self, in a
  # mutating method): its writes go to a slot keyed by the call's tag, merged
  # back into the caller's env when the call returns (see call_node / merge_boxes).
  defp make_block(%{"type" => "block_node"} = b, env) do
    tag = make_ref()
    PD.put({:rubeam_box, tag}, %{})
    PD.put(:rubeam_boxes, [tag | PD.get(:rubeam_boxes, [])])
    {%Proc{params: params(b["parameters"]), body: b["body"], env: env, break_tag: tag}, tag, env}
  end

  defp make_block(%{"type" => "block_argument_node", "expression" => nil}, env),
    do: {env.block, nil, env}

  defp make_block(%{"type" => "block_argument_node", "expression" => e}, env) do
    {v, env} = ev(e, env)

    blk =
      case v do
        {:sym, s} -> {:symproc, s}
        nil -> nil
        %Proc{} -> v
        {:symproc, _} -> v
        {:compose, _, _} -> v
        other -> RubyError.raise!("TypeError", "wrong argument type #{Values.class_of(other)} (expected Proc)")
      end

    {blk, nil, env}
  end

  # the slots opened while evaluating one call, merged into its env
  defp with_boxes(env, f) do
    depth = length(PD.get(:rubeam_boxes, []))
    {v, env2} = f.()
    {mine, rest} = Enum.split(PD.get(:rubeam_boxes, []), length(PD.get(:rubeam_boxes, [])) - depth)
    PD.put(:rubeam_boxes, rest)

    env2 =
      Enum.reduce(Enum.reverse(mine), env2, fn tag, env ->
        writes = PD.delete({:rubeam_box, tag}) || %{}

        Enum.reduce(writes, env, fn
          # (in a block of a block, self is the outer one's to hand back too)
          {:__self__, s}, env ->
            if is_map_key(env.locals, "__box_self__") and env.box != nil and PD.get({:rubeam_box, env.box}) != nil,
              do: box_write(env, :__self__, s),
              else: %{env | self: s}

          {name, val}, env -> box_assign(env, name, val)
        end)
      end)

    _ = env
    {v, env2}
  end

  # a write merged back from a block: may itself be a captured variable of an
  # enclosing block, whose slot then records it
  defp box_assign(env, name, val) do
    cond do
      not MapSet.member?(env.captured, name) -> put_local(env, name, val)
      env.box != nil and PD.get({:rubeam_box, env.box}) != nil -> box_write(env, name, val)
      true -> assign(env, name, val)
    end
  end

  defp box_write(env, key, val) do
    PD.put({:rubeam_box, env.box}, Map.put(PD.get({:rubeam_box, env.box}), key, val))
    if key == :__self__, do: %{env | self: val}, else: put_local(env, key, val)
  end


  @doc "Call with implicit self: user methods (incl. private top-level defs), then Kernel."
  def call_self(name, args, kw, blk, env) do
    case user_method(env.self, name, env.program, true) do
      nil ->
        case Builtins.kernel(name, args, kw, blk, env) do
          {:ok, v} -> v
          :none -> call(env.self, name, args, kw, blk, env)
        end

      m ->
        invoke_value(m, env.self, args, kw, blk, env)
    end
  end

  @doc "Dispatch a method call on an explicit receiver."
  # Builtin values only have user methods when the program reopens their class
  # (compiled: see RuBEAM.Runtime.ext); otherwise skip the lookup.
  # (a core value: a method a reopened core class adds, one defined at run time, or the builtin)
  def call(recv, name, args, kw, blk, env) when not is_struct(recv, Obj) and not (is_tuple(recv) and elem(recv, 0) == :class),
    do: RuBEAM.Runtime.call(env, recv, name, args, kw, blk)

  def call(recv, name, args, kw, blk, env) do
    case user_method(recv, name, env.program, false) do
      nil -> no_user_method(recv, name, args, kw, blk, env)
      m -> invoke_value(m, recv, args, kw, blk, env)
    end
  end

  @doc "a call whose receiver's class has no user method of that name"
  def no_user_method({:class, c}, "new", args, kw, blk, env), do: construct(c, args, kw, blk, env)
  # the original constructor, kept by `alias_method :create, :new`
  def no_user_method({:class, c}, "__orig_new", args, kw, blk, env), do: construct(c, args, kw, blk, env)

  # a class-level method_missing (Rails::Railtie's, which sends what the class
  # doesn't have to its instance: `BenchApp.initialize!`): after the builtin
  # class methods, as in Ruby
  def no_user_method({:class, c} = recv, name, args, kw, blk, env) when name != "method_missing" do
    case class_method_missing(c, env.program) do
      nil ->
        Builtins.call(recv, name, with_kw(args, kw), blk, env)

      mm ->
        try do
          Builtins.call(recv, name, with_kw(args, kw), blk, env)
        rescue
          e in RubyError ->
            if match?(%Obj{class: "NoMethodError"}, e.value) and String.contains?(to_string(RuBEAM.Values.exc_message(e.value)), "'#{name}'"),
              do: invoke_value(mm, recv, [{:sym, name} | args], kw, blk, env),
              else: reraise(e, __STACKTRACE__)
        end
    end
  end

  def no_user_method(recv, name, args, kw, blk, env), do: RuBEAM.Runtime.builtin_kw(recv, name, args, kw, blk, env)

  # whether c has a class-level method_missing follows from the class table
  # alone: kept (MethodCache.static), the chain walked only for the few that do.
  # Every builtin class method called on a class (`Process.clock_gettime`)
  # asked, about 40 times a request.
  def class_method_missing?(c, program), do: class_method_missing(c, program) != nil

  defp class_method_missing(c, %{main: _} = program) do
    if MethodCache.static(program, {:class_mm?, c}, fn -> find_in_chain(c, program, &Map.get(&1.smethods, "method_missing")) != nil end),
      do: find_in_chain(c, program, &Map.get(&1.smethods, "method_missing"))
  end

  defp class_method_missing(c, program), do: find_in_chain(c, program, &Map.get(&1.smethods, "method_missing"))

  def user_method({:class, c}, name, %{main: _} = program, allow_private),
    do: MethodCache.method(program, {:class, c, name, allow_private}, name, fn -> find_class_method(c, name, program, allow_private) end)

  def user_method({:class, c}, name, program, allow_private), do: find_class_method(c, name, program, allow_private)

  def user_method(%Obj{mod: m, class: c}, name, %{main: _} = program, allow_private) when m != nil,
    do: MethodCache.instance(program, m, c, name, allow_private, fn -> find_instance_method(c, name, program, allow_private) end)

  def user_method(recv, name, %{main: _} = program, allow_private) do
    c = Values.class_of(recv)
    MethodCache.method(program, {:instance, c, name, allow_private}, name, fn -> find_instance_method(c, name, program, allow_private) end)
  end

  def user_method(recv, name, program, allow_private), do: find_instance_method(Values.class_of(recv), name, program, allow_private)

  # Module's own methods, which a class finds before Object's and Kernel's:
  # ActiveSupport's `Kernel#class_eval` (singleton_class.class_eval) must not
  # answer for a class, whose singleton class is itself here
  @module_builtins ~w(class_eval module_eval class_exec module_exec instance_method public_instance_method
                      const_get const_set const_defined? constants ancestors included_modules include?
                      method_defined? public_method_defined? private_method_defined? instance_methods
                      private_instance_methods define_method alias_method remove_method undef_method
                      attr_reader attr_writer attr_accessor name)

  # (a method defined at run time: {:dynamic_in, the class whose table has it, entry})
  defp find_class_method(c, name, program, allow_private) do
    find_in_chain(c, program, fn k ->
      Map.get(k.smethods, name) || (is_map_key(program, :main) && RuBEAM.Runtime.dyn_method(program, RuBEAM.Runtime.singleton_key(k.name), name)) || extended_method(k, name, program)
    end) ||
      class_object_method(c, name, program, allow_private)
  end

  # what a module the class extends got at run time (`ClassMethods.class_eval "def …"`)
  defp extended_method(%{extends: [_ | _] = extends}, name, %{main: _} = program),
    do: Enum.find_value(extends, &RuBEAM.Runtime.dyn_method(program, &1, name))

  defp extended_method(_, _, _), do: nil

  @doc "a class is a Class and a Module: their reopenings (`class Module; def module_parent`), and an Object"
  def class_object_method(c, name, program, allow_private) do
    Enum.find_value(["Class", "Module"], fn k -> program.classes[k] && seen_method(program.classes[k], name, allow_private) end) ||
      objects_method(c, name, program, allow_private)
  end

  # `Foo.present?`. What core classes and modules have
  # themselves comes before it (`Time.now`, `Foo.name`)
  defp objects_method(c, name, program, allow_private) do
    cores =
      if allow_private,
        do: name in @module_builtins,
        else:
          RuBEAM.MethodTables.class?(name) or
            RuBEAM.MethodTables.own?(name, &(&1 == c or Values.subclass?(c, &1, program)))

    if not cores, do: find_in_chain("Object", program, &seen_method(&1, name, allow_private))
  end

  @doc "{:private or :protected, the method} of Object's own that `Foo.send(name)` runs, or nil"
  def private_object_method(c, name, program) do
    if not (RuBEAM.MethodTables.class?(name) or RuBEAM.MethodTables.own?(name, &(&1 == c or Values.subclass?(c, &1, program)))) do
      # (the first that has it, which class_object_method finds)
      has = fn k -> if m = Map.get(k.methods, name), do: {(k.privates && k.privates[name]) || :public, m} end

      case Enum.find_value(["Class", "Module"], &(program.classes[&1] && has.(program.classes[&1]))) || find_in_chain("Object", program, has) do
        {:public, _} -> nil
        found -> found
      end
    end
  end

  # (one below `private` is in `privates`; one at the top of the file says so itself)
  defp seen_method(k, name, allow_private) do
    if allow_private or k.privates == nil or k.privates[name] in [nil, :public],
      do: public_method(Map.get(k.methods, name) || compiled_attr(k, name), allow_private)
  end

  # `class Object; attr_accessor :note`: the functions compiled for it
  defp compiled_attr(%{mod: mod, attrs: attrs}, name) when mod != nil do
    if List.keymember?(attrs, String.trim_trailing(name, "="), 0) and Code.ensure_loaded?(mod) do
      plain = String.to_atom("rb_" <> name <> "__plain")
      fun = String.to_atom("rb_" <> name)

      cond do
        RuBEAM.Runtime.exported?(mod, plain) -> {:compiled, mod, plain, false}
        RuBEAM.Runtime.exported?(mod, fun) -> {:compiled, mod, fun, false}
        true -> nil
      end
    end
  end

  defp compiled_attr(_, _), do: nil

  defp find_instance_method(c, name, program, allow_private) do
    found =
      find_in_chain(c, program, fn k ->
        # (a method defined at boot replaces an attr of the same name:
        # `attr_accessor :primary_key` then `define_method(:primary_key)`)
        Map.get(k.methods, name) ||
          (is_map_key(program, :main) && RuBEAM.Runtime.dyn_method(program, k.name, name)) ||
          if(List.keymember?(k.attrs, name, 0), do: {:reader, String.to_atom("@" <> name)}) ||
          writer(k.attrs, name)
      end)

    case found do
      %Method{private: true} when not allow_private -> nil
      {:compiled, _, _, true} when not allow_private -> nil
      other -> other
    end
  end

  @doc "`*v`: an object with a to_a gives what that returns (a Set, a Struct, a Relation)"
  def splat(%RuBEAM.Obj{} = v, env) do
    # (its own, or Enumerable's)
    if user_method(v, "to_a", env.program, true) != nil or (not is_map_key(v.ivars, :__value__) and Values.is_a?(v, "Enumerable", env.program)),
      do: v |> call("to_a", [], nil, nil, env) |> Values.to_list(),
      else: Values.to_list(v)
  end

  def splat(v, _env), do: Values.to_list(v)

  @doc "is the method the object would run a private (or protected) one"
  def private?(recv, name, program), do: visibility(recv, name, program) != :public

  @doc "how the object answers a call of name from outside: :public (or not at all), :private or :protected"
  def visibility(_recv, name, _program) when name in ~w(initialize initialize_copy initialize_clone initialize_dup respond_to_missing?), do: :private

  # (a compiled program's answers are kept until a method is defined, as the methods themselves are)
  def visibility({:class, c}, name, %{main: _} = program),
    do: MethodCache.method(program, {:class_visibility, c, name}, name, fn -> found_visibility({:class, c}, name, program) end) || :public

  def visibility(recv, name, %{main: _} = program) do
    MethodCache.method(program, {:visibility, Values.class_of(recv), is_struct(recv, Obj), name}, name, fn -> found_visibility(recv, name, program) end) || :public
  end

  def visibility(recv, name, program), do: found_visibility(recv, name, program) || :public

  defp found_visibility({:class, c}, name, program) do
    find_in_chain(c, program, fn k ->
      (k.sprivates != nil && k.sprivates[name]) || if(is_map_key(k.smethods, name), do: :public) || module_visibility(k.extends, name, program)
    end) || with({v, _} <- private_object_method(c, name, program), do: v, else: (_ -> nil))
  end

  defp found_visibility(recv, name, program) do
    main = program[:main]

    find_in_chain(Values.class_of(recv), program, fn k ->
      cond do
        v = main && RuBEAM.Runtime.dyn_visibility(main, k.name, name) -> v
        main != nil and is_map_key(RuBEAM.Runtime.dyn_table(main, k.name), name) -> :public
        is_map_key(k.methods, name) or List.keymember?(k.attrs, name, 0) ->
          # (a method at the top of a file is a private one of every object. A core
          # value may have its own of that name, which isn't in this table)
          (k.privates != nil && k.privates[name]) ||
            if(is_struct(recv, Obj) and match?({:compiled, _, _, true}, k.methods[name]), do: :private, else: :public)
        v = k.privates != nil && k.privates[name] -> v
        main != nil -> module_visibility(RuBEAM.Runtime.dyn_includes(main, k.name) ++ k.includes, name, program)
        true -> nil
      end
    end)
  end

  # of a method that one of the modules got at run time
  defp module_visibility([_ | _] = modules, name, %{main: main}) do
    Enum.find_value(modules, fn m ->
      if is_map_key(RuBEAM.Runtime.dyn_table(main, m), name), do: RuBEAM.Runtime.dyn_visibility(main, m, name) || :public
    end)
  end

  defp module_visibility(_, _, _), do: nil

  # `attr_accessor :x`'s x= (compiled inline at static call sites)
  defp writer(attrs, name) do
    if String.ends_with?(name, "=") do
      a = String.trim_trailing(name, "=")
      if Enum.any?(attrs, &match?({^a, :accessor}, &1)), do: {:writer, String.to_atom("@" <> a)}
    end
  end

  defp public_method(%Method{private: true}, false), do: nil
  defp public_method({:compiled, _, _, true}, false), do: nil
  defp public_method(m, _), do: m

  def find_in_chain(nil, _program, _f), do: nil

  def find_in_chain(c, program, f) do
    case program.classes[c] do
      nil -> nil
      k -> f.(k) || find_in_chain(k.superclass, program, f)
    end
  end

  @doc false
  def invoke_value({:compiled, mod, fun, _}, recv, args, kw, blk, _env), do: apply(mod, fun, [recv, args, kw, blk])
  def invoke_value({:dynamic, e}, recv, args, kw, blk, env), do: RuBEAM.Runtime.call_dyn(env, recv, e, args, kw, blk)
  def invoke_value({:reader, iv}, %Obj{ivars: ivars}, [], nil, _blk, _env), do: RuBEAM.Holder.get(ivars, iv)

  def invoke_value({:writer, _}, _recv, [v], nil, _blk, _env), do: v

  def invoke_value({:reader, iv}, _recv, args, _kw, _blk, _env),
    do: RubyError.raise!("ArgumentError", "wrong number of arguments (given #{length(args)}, expected 0) for #{iv}")

  def invoke_value(%Method{} = m, recv, args, kw, blk, env),
    do: elem(invoke(m, recv, args, kw, blk, env), 0)

  @doc "Invoke a user method. Returns `{value, method_env}` (callers that construct objects need the final self)."
  def invoke(%Method{} = m, self, args, kw, blk, env, init? \\ false, mut? \\ false) do
    frame = make_ref()

    menv = %Env{
      program: env.program,
      self: self,
      block: blk,
      frame: frame,
      init?: init?,
      mut?: mut?,
      ctx: %{owner: m.owner, name: m.name, args: args, kw: kw, block: blk}
    }

    menv = bind(m.params, args, kw, blk, menv, :strict, m.name)
    # $~ / $1 are frame-local: restore the caller's last match on exit
    saved = RuBEAM.Regexp.last()

    try do
      ev(m.body, menv)
    catch
      :throw, {:rubeam_return, ^frame, v, env2} -> {v, %{menv | self: env2.self, locals: env2.locals}}
    after
      RuBEAM.Regexp.restore(saved)
    end
  end

  @doc "`Class.new(base)`, but for those the compiler makes hidden classes of (Lower.nameless_classes)"
  def class_at_run_time!(base) do
    RubyError.raise!("NotImplementedError", "RuBEAM can't make a class while the program runs (Class.new(#{base})): " <>
      "write `class Name < #{base}`, or assign it to a constant")
  end

  @doc "The module whose __new__ makes c's objects, or nil (a reopened Hash/Array/String is still built by the core)"
  def compiled_class(c, _env) when c in ["Array", "Hash", "String", "Object", "Regexp", "Range", "Module"], do: nil

  def compiled_class(c, env) do
    case env.program.classes[c] do
      %{mod: m} -> m
      _ -> nil
    end
  end

  def construct("Class", [{:class, base} | _], _, _, _), do: class_at_run_time!(base)

  def construct(c, args, kw, blk, env) do
    compiled = compiled_class(c, env)

    cond do
      compiled ->
        apply(compiled, :__new__, [args, kw, blk])

      c in ["Array", "Hash", "String", "Object"] ->
        Builtins.new_builtin(c, with_kw(args, kw), blk, env)

      # builtins whose `new` is a class method (Regexp.new(src, opts), Range.new(a, b))
      c in ["Regexp", "Range", "Module"] ->
        Builtins.call({:class, c}, "new", with_kw(args, kw), blk, env)

      Values.builtin?(c) and not Values.subclass?(c, "Exception", env.program) ->
        RubyError.raise!("NoMethodError", "undefined method 'new' for class #{c}")

      true ->
        obj = %Obj{class: c}

        obj =
          case Values.value_base(c, env.program) do
            nil -> obj
            base -> %{obj | ivars: %{__value__: Values.empty_value(base)}}
          end

        case find_in_chain(c, env.program, fn k -> Map.get(k.methods, "initialize") end) do
          nil ->
            case Values.value_base(c, env.program) do
              base when base != nil and (args != [] or kw != []) ->
                %{obj | ivars: Map.put(obj.ivars, :__value__, Builtins.new_builtin(base, with_kw(args, kw), blk, env))}

              _ ->
                default_init(obj, args, kw, env)
            end

          m ->
            {_, menv} = invoke(m, obj, args, kw, blk, env, true)
            menv.self
        end
    end
  end

  # No initialize: exceptions take a message; classes with attrs get a Data-like
  # constructor accepting positional or keyword arguments.
  # Errno::X messages start with the system's text for the error ("No such file or directory - path")
  @errno_text %{
    "Errno::ENOENT" => "No such file or directory", "Errno::EACCES" => "Permission denied", "Errno::EEXIST" => "File exists",
    "Errno::EINVAL" => "Invalid argument", "Errno::EPIPE" => "Broken pipe", "Errno::ECONNRESET" => "Connection reset by peer",
    "Errno::ECONNREFUSED" => "Connection refused", "Errno::ECONNABORTED" => "Software caused connection abort",
    "Errno::EMFILE" => "Too many open files", "Errno::EISDIR" => "Is a directory", "Errno::ENOTDIR" => "Not a directory",
    "Errno::ETIMEDOUT" => "Operation timed out", "Errno::EAGAIN" => "Resource temporarily unavailable",
    "Errno::EWOULDBLOCK" => "Resource temporarily unavailable", "Errno::EBADF" => "Bad file descriptor",
    "Errno::ENOTEMPTY" => "Directory not empty", "Errno::EADDRINUSE" => "Address already in use",
    "Errno::EPERM" => "Operation not permitted", "Errno::ENOSPC" => "No space left on device", "Errno::EINTR" => "Interrupted system call",
    "Errno::EHOSTUNREACH" => "No route to host", "Errno::ENETUNREACH" => "Network is unreachable",
    "Errno::ENOTCONN" => "Socket is not connected", "Errno::ESPIPE" => "Illegal seek",
    "Errno::EADDRNOTAVAIL" => "Can't assign requested address",
    "Errno::ECHILD" => "No child processes",
    "Errno::EHOSTDOWN" => "Host is down",
    "Errno::EINPROGRESS" => "Operation now in progress",
    "Errno::EIO" => "Input/output error",
    "Errno::EISCONN" => "Socket is already connected",
    "Errno::ELOOP" => "Too many levels of symbolic links",
    "Errno::ENAMETOOLONG" => "File name too long",
    "Errno::ENETDOWN" => "Network is down",
    "Errno::ENFILE" => "Too many open files in system",
    "Errno::ENOBUFS" => "No buffer space available",
    "Errno::ENOEXEC" => "Exec format error",
    "Errno::ENOMEM" => "Cannot allocate memory",
    "Errno::ENOSYS" => "Function not implemented",
    "Errno::ENOTSUP" => "Operation not supported",
    "Errno::EOPNOTSUPP" => "Operation not supported on socket",
    "Errno::EPROTO" => "Protocol error",
    "Errno::EALREADY" => "Operation already in progress",
    "Errno::EAFNOSUPPORT" => "Address family not supported by protocol family",
    "Errno::EDESTADDRREQ" => "Destination address required",
    "Errno::EMSGSIZE" => "Message too long",
    "Errno::ENETRESET" => "Network dropped connection on reset",
    "Errno::ENOPROTOOPT" => "Protocol not available",
    "Errno::ENOTSOCK" => "Socket operation on non-socket",
    "Errno::EPFNOSUPPORT" => "Protocol family not supported",
    "Errno::EPROTONOSUPPORT" => "Protocol not supported",
    "Errno::EPROTOTYPE" => "Protocol wrong type for socket",
    "Errno::ESHUTDOWN" => "Can't send after socket shutdown",
    "Errno::ESOCKTNOSUPPORT" => "Socket type not supported",
    "Errno::EBUSY" => "Resource busy",
    "Errno::ECANCELED" => "Operation canceled",
    "Errno::EDEADLK" => "Resource deadlock avoided",
    "Errno::EDOM" => "Numerical argument out of domain",
    "Errno::ERANGE" => "Result too large",
    "Errno::EFAULT" => "Bad address",
    "Errno::EFBIG" => "File too large",
    "Errno::ENOLCK" => "No locks available",
    "Errno::ENXIO" => "Device not configured",
    "Errno::ENOTTY" => "Inappropriate ioctl for device",
    "Errno::EMLINK" => "Too many links",
    "Errno::ETXTBSY" => "Text file busy",
    "Errno::ENODEV" => "Operation not supported by device",
    "Errno::EBADMSG" => "Bad message",
    "Errno::EROFS" => "Read-only file system",
    "Errno::ESRCH" => "No such process",
    "Errno::EXDEV" => "Cross-device link"
  }

  defp errno_text(nil, _program), do: nil

  defp errno_text(class, program) do
    case @errno_text do
      %{^class => text} -> text
      _ ->
        sup = (program.classes[class] && program.classes[class].superclass) || Values.builtin_superclass(class)
        if sup in [nil, "SystemCallError", "StandardError", "Object"], do: nil, else: errno_text(sup, program)
    end
  end

  def default_init(obj, args, kw, env) do
    fields = all_attrs(obj.class, env.program)

    cond do
      Values.is_a?(obj, "Exception", env.program) ->
        msg =
          case errno_text(obj.class, env.program) do
            nil -> List.first(args) || obj.class
            text -> if args == [] or List.first(args) == nil, do: text, else: "#{text} - #{List.first(args)}"
          end

        iv = Map.put(obj.ivars, :__message, msg)
        # NameError.new(message, name)
        iv = if length(args) > 1 and Values.is_a?(obj, "NameError", env.program), do: Map.put(iv, :__name, Enum.at(args, 1)), else: iv
        # KeyError.new(message, receiver:, key:)
        iv =
          if is_list(kw) and (Values.is_a?(obj, "KeyError", env.program) or Values.is_a?(obj, "NoMatchingPatternKeyError", env.program)),
            do: Enum.reduce(kw, iv, fn {{:sym, "key"}, v}, iv -> Map.put(iv, :__key, v); {{:sym, "receiver"}, v}, iv -> Map.put(iv, :__receiver, v)
                                       {{:sym, "matchee"}, v}, iv -> Map.put(iv, :__matchee, v); _, iv -> iv end),
            else: iv

        %{obj | ivars: iv}

      args == [] and kw == nil ->
        obj

      fields != [] and args == [] ->
        given = for {{:sym, k}, v} <- kw, into: %{}, do: {k, v}

        case {fields -- Map.keys(given), Map.keys(given) -- fields} do
          {[], []} -> %{obj | ivars: Map.new(given, fn {k, v} -> {String.to_atom("@" <> k), v} end)}
          {[m | _], _} -> RubyError.raise!("ArgumentError", "missing keyword: :#{m}")
          {_, [u | _]} -> RubyError.raise!("ArgumentError", "unknown keyword: :#{u}")
        end

      fields != [] and length(args) == length(fields) and kw == nil ->
        %{obj | ivars: Map.new(Enum.zip(fields, args), fn {k, v} -> {String.to_atom("@" <> k), v} end)}

      true ->
        RubyError.raise!(
          "ArgumentError",
          "wrong number of arguments (given #{length(args)}, expected #{length(fields)}) for #{obj.class}.new"
        )
    end
  end

  @doc "the attributes of a class and those it inherits, as declared"
  def all_attrs(nil, _), do: []

  def all_attrs(c, program) do
    case program.classes[c] do
      nil -> []
      k -> all_attrs(k.superclass, program) ++ Enum.map(k.attrs, &elem(&1, 0))
    end
  end

  defp do_super(_args, _kw, _blk, %Env{ctx: nil}),
    do: RubyError.raise!("RuntimeError", "super called outside of method")

  defp do_super(args, kw, blk, %Env{ctx: %{owner: owner, name: name}} = env) do
    sup = env.program.classes[owner].superclass
    kind = if match?({:class, _}, env.self), do: :smethods, else: :methods
    m = find_in_chain(sup, env.program, fn k -> Map.get(Map.fetch!(k, kind), name) end)

    cond do
      m != nil and env.init? ->
        {v, menv} = invoke(m, env.self, args, kw, blk, env, true)
        {v, %{env | self: menv.self}}

      m != nil ->
        {elem(invoke(m, env.self, args, kw, blk, env), 0), env}

      name == "initialize" and env.init? ->
        base = default_init(%Obj{class: sup}, args, kw, env)
        {nil, %{env | self: %{env.self | ivars: Map.merge(env.self.ivars, base.ivars)}}}

      true ->
        RubyError.raise!("NoMethodError", "super: no superclass method '#{name}'")
    end
  end

  # ===================================================================
  # Blocks
  # ===================================================================

  def call_block(nil, _args, _env), do: RubyError.raise!("LocalJumpError", "no block given (yield)")
  def call_block({:symproc, name}, [recv | rest], env), do: call(recv, name, rest, nil, nil, env)
  def call_block({:method, r, name}, args, env), do: RuBEAM.Runtime.send_call(env, r, name, args, nil, nil)
  def call_block({:compose, f, g}, args, env), do: call_block(g, [call_block(f, args, env)], env)
  def call_block(%Proc{body: {:native, f}}, [x | _], env), do: f.(x, env)
  def call_block(%Proc{body: {:compiled, f}}, args, _env), do: f.(args)
  def call_block(%Proc{body: {:self_compiled, f, _}}, args, _env), do: f.(args)
  def call_block(f, args, _env) when is_function(f, 1), do: f.(args)

  def call_block(%Proc{} = pr, args, env) do
    {blk, args} = RuBEAM.Runtime.block_arg(args)
    outer = pr.env
    names = param_names(pr.params)

    captured =
      outer.captured
      |> MapSet.union(MapSet.new(Map.keys(outer.locals)))
      |> MapSet.difference(MapSet.new(names))

    # earlier invocations' writes to captured variables (and self)
    writes = (pr.break_tag && PD.get({:rubeam_box, pr.break_tag})) || %{}
    self_box? = (outer.init? or outer.mut?) and is_struct(outer.self, Obj)

    benv = %{
      outer
      | program: env.program,
        ens: [],
        init?: false,
        mut?: false,
        captured: captured,
        break_tag: pr.break_tag || outer.break_tag,
        box: if(PD.get({:rubeam_box, pr.break_tag}) != nil, do: pr.break_tag),
        locals: Map.merge(outer.locals, Map.delete(writes, :__self__)) |> then(&if(self_box?, do: Map.put(&1, "__box_self__", true), else: &1)),
        self: Map.get(writes, :__self__, outer.self)
    }

    mode = if pr.lambda, do: :strict, else: :block
    benv = bind(pr.params, args, nil, blk, benv, mode, "block")

    if pr.lambda do
      frame = make_ref()

      try do
        elem(ev(pr.body, %{benv | frame: frame}), 0)
      catch
        :throw, {:rubeam_return, ^frame, v, _} -> v
        :throw, {:rubeam_next, v, _} -> v
      end
    else
      try do
        elem(ev(pr.body, benv), 0)
      catch
        :throw, {:rubeam_next, v, _} -> v
      end
    end
  end

  # ===================================================================
  # Parameters
  # ===================================================================

  @empty_params %{req: [], opt: [], rest: nil, posts: 0, open?: true, last: [], kw: [], kwrest: nil, block: nil}

  def params(nil), do: @empty_params
  def params(%{"type" => "block_parameters_node", "parameters" => p}), do: params(p)
  def params(%{"type" => "it_parameters_node"}), do: %{@empty_params | req: ["it"]}

  def params(%{"type" => "numbered_parameters_node", "maximum" => m}),
    do: %{@empty_params | req: Enum.map(1..m, &"_#{&1}")}

  def params(%{"type" => "parameters_node"} = p) do
    %{
      req: Enum.map(p["requireds"], &req_name/1),
      opt: Enum.map(p["optionals"], &{&1["name"], &1["value"]}),
      rest: p["rest"] && (p["rest"]["name"] || "*"),
      # (`*r, z`: how many come off the end of the rest, and whether there's a `*` at all: RuBEAM.Desugar)
      posts: length((p["rest"] || %{})["__posts"] || []),
      open?: (p["rest"] || %{})["__open"] != false,
      # (a block's after an optional one or a splat: Compiler.rest_block binds them. A method's are RuBEAM.Desugar's)
      last: Enum.map(p["posts"], & &1["name"]),
      kw: Enum.map(p["keywords"], fn k -> {k["name"], k["value"] || :required} end),
      # **opts (or bare **) collects the keywords not named above
      kwrest:
        case p["keyword_rest"] do
          %{"type" => "keyword_rest_parameter_node"} = r -> r["name"] || "**"
          _ -> nil
        end,
      block: p["block"] && (p["block"]["name"] || "&")
    }
  end

  defp req_name(%{"type" => "required_parameter_node", "name" => n}), do: n

  defp req_name(_),
    do: RubyError.raise!("NotImplementedError", "destructuring parameters aren't supported yet")

  defp param_names(ps) do
    ps.req ++ Enum.map(ps.opt, &elem(&1, 0)) ++ List.wrap(ps.rest) ++
      Enum.map(ps.kw, &elem(&1, 0)) ++ List.wrap(ps.kwrest) ++ List.wrap(ps.block)
  end

  defp bind(ps, args, kw, blk, env, mode, name) do
    if ps.last != [], do: RubyError.raise!("NotImplementedError", "the interpreter can't bind a block's parameters after an optional one or a splat: run it compiled")

    {args, kw} = if (ps.kw == [] and ps.kwrest == nil) and kw != nil, do: {args ++ [Values.mh({:hash, kw})], nil}, else: {args, kw}
    nreq = length(ps.req)
    nopt = length(ps.opt)
    # (a method's parameters after an optional one or a splat: its body takes them off the end of the rest, see Desugar.posts)
    least = nreq + ps.posts
    open? = ps.rest != nil and ps.open?

    args =
      if mode == :block and match?([l] when is_list(l), args) and
           (nreq + nopt > 1 or (ps.rest != nil and nreq + nopt > 0)),
         do: hd(args),
         else: args

    n = length(args)

    if mode == :strict and (n < least or (not open? and n > least + nopt)) do
      expected =
        cond do
          open? -> "#{least}+"
          nopt > 0 -> "#{least}..#{least + nopt}"
          true -> "#{least}"
        end

      RubyError.raise!("ArgumentError", "wrong number of arguments (given #{n}, expected #{expected}) in '#{name}'")
    end

    {req_vals, rest} = Enum.split(args, nreq)
    req_vals = req_vals ++ List.duplicate(nil, nreq - length(req_vals))
    env = Enum.reduce(Enum.zip(ps.req, req_vals), env, fn {k, v}, e -> put_local(e, k, v) end)

    {env, rest} =
      Enum.reduce(ps.opt, {env, rest}, fn
        {pn, _default}, {env, [v | rest]} when length(rest) >= ps.posts ->
          {put_local(env, pn, v), rest}

        {pn, default}, {env, rest} ->
          {v, env} = ev(default, env)
          {put_local(env, pn, v), rest}
      end)

    env = if ps.rest, do: put_local(env, ps.rest, rest), else: env
    env = bind_kw(ps.kw, kw || [], env, if(ps.kwrest, do: :lenient, else: mode))

    env =
      if ps.kwrest do
        known = Enum.map(ps.kw, &{:sym, elem(&1, 0)})
        put_local(env, ps.kwrest, Values.mh({:hash, Enum.reject(kw || [], fn {k, _} -> k in known end)}))
      else
        env
      end

    if ps.block, do: put_local(env, ps.block, blk), else: env
  end

  defp bind_kw([], _pairs, env, _mode), do: env

  defp bind_kw(kws, pairs, env, mode) do
    known = Enum.map(kws, &elem(&1, 0))

    if mode == :strict do
      case for({{:sym, k}, _} <- pairs, k not in known, do: k) do
        [] -> :ok
        [u | _] -> RubyError.raise!("ArgumentError", "unknown keyword: :#{u}")
      end
    end

    Enum.reduce(kws, env, fn {k, default}, env ->
      case List.keyfind(pairs, {:sym, k}, 0) do
        {_, v} ->
          put_local(env, k, v)

        nil when default == :required ->
          RubyError.raise!("ArgumentError", "missing keyword: :#{k}")

        nil ->
          {v, env} = ev(default, env)
          put_local(env, k, v)
      end
    end)
  end

  # ===================================================================
  # Helpers
  # ===================================================================

  def const(env, name) do
    cond do
      Map.has_key?(env.program.consts, name) -> env.program.consts[name]
      Map.has_key?(env.program.classes, name) -> {:class, name}
      name in ["Comparable", "Kernel"] -> {:class, name}
      Map.has_key?(Values.globals(), name) -> Values.globals()[name]
      true -> RubyError.raise!("NameError", "uninitialized constant #{name}")
    end
  end

  defp map_ev(nodes, env) do
    {vals, env} = Enum.reduce(nodes, {[], env}, fn n, {acc, env} ->
      {v, env} = ev(n, env)
      {[v | acc], env}
    end)

    {Enum.reverse(vals), env}
  end

  defp args_value(nil, env), do: {nil, env}

  defp args_value(args, env) do
    case eval_args(args, env) do
      {[v], nil, env} -> {v, env}
      {vs, kw, env} -> {with_kw(vs, kw), env}
    end
  end

  defp run_loop(pred, body, env, want) do
    tag = make_ref()
    old = env.break_tag
    {v, env} = do_loop(pred, body, %{env | break_tag: tag}, want, tag)
    {v, %{env | break_tag: old}}
  end

  defp do_loop(pred, body, env, want, tag) do
    {c, env} = ev(pred, env)

    if Values.truthy(c) == want do
      result =
        try do
          {:cont, elem(ev(body, env), 1)}
        catch
          :throw, {:rubeam_break, ^tag, v, e} -> {:break, v, e}
          :throw, {:rubeam_next, _v, e} -> {:cont, e}
        end

      case result do
        {:cont, env} -> do_loop(pred, body, env, want, tag)
        {:break, v, env} -> {v, env}
      end
    else
      {nil, env}
    end
  end

  defp match_when([], _s, else_c, env), do: ev(else_c, env)

  defp match_when([w | rest], s, else_c, env) do
    {hit, env} =
      Enum.reduce_while(w["conditions"], {false, env}, fn c, {_, env} ->
        {pat, env} = ev(c, env)

        ok =
          if s == :__no_subject__,
            do: Values.truthy(pat),
            else: Values.truthy(call(pat, "===", [s], nil, nil, env))

        if ok, do: {:halt, {true, env}}, else: {:cont, {false, env}}
      end)

    if hit, do: ev(w["statements"], env), else: match_when(rest, s, else_c, env)
  end

  # `rescue Encoding::UndefinedConversionError`: a constant path names the class directly
  defp rescue_classes(%{"type" => "splat_node", "expression" => e}, env),
    do: RuBEAM.Runtime.rescue_names([{:splat, elem(ev(e, env), 0)}])

  defp rescue_classes(c, env), do: [rescue_class(c, env)]

  defp rescue_class(%{"type" => "constant_path_node"} = c, env) do
    case const_path_name(c) do
      nil -> (fn {{:class, name}, _} -> name end).(ev(c, env))
      name -> name
    end
  end

  defp rescue_class(c, env) do
    {{:class, name}, _} = ev(c, env)
    name
  end

  defp const_path_name(%{"type" => "constant_read_node", "name" => n}), do: n
  defp const_path_name(%{"type" => "constant_path_node", "parent" => p, "name" => n}) when p != nil do
    case const_path_name(p) do
      nil -> nil
      parent -> parent <> "::" <> n
    end
  end
  defp const_path_name(_), do: nil

  defp rescue_with(nil, e, st, _env), do: reraise(e, st)

  defp rescue_with(r, e, st, env) do
    exc = to_exception(e)

    classes =
      case r["exceptions"] do
        [] -> ["StandardError"]
        list -> Enum.flat_map(list, &rescue_classes(&1, env))
      end

    if Enum.any?(classes, &Values.is_a?(exc, &1, env.program)) do
      env =
        case r["reference"] do
          nil -> env
          target -> assign_target(target, exc, env)
        end

      Builtins.rescuing(exc, fn -> ev(r["statements"], env) end)
    else
      rescue_with(r["subsequent"], e, st, env)
    end
  end

  def to_exception(%RubyError{value: v}), do: v
  def to_exception(%ArithmeticError{}) do
    if System.get_env("RUBEAM_DEBUG") == "raise", do: IO.puts(:stderr, "[raise] arithmetic\n" <> dbg_stack())
    exc("ZeroDivisionError", "divided by 0")
  end

  def to_exception(e) do
    msg = Exception.message(Exception.normalize(:error, e))
    if System.get_env("RUBEAM_DEBUG") == "raise", do: IO.puts(:stderr, "[raise] internal: #{msg}\n" <> dbg_stack())

    # a core method given what it can't take, found out inside it: Ruby's errors
    # for that are of these classes, if with other words
    class =
      case e do
        %FunctionClauseError{} -> "TypeError"
        %CaseClauseError{} -> "TypeError"
        %ArgumentError{} -> "ArgumentError"
        :badarg -> "ArgumentError"
        :function_clause -> "TypeError"
        _ -> "StandardError"
      end

    exc(class, msg)
  end

  # (called in the rescue that converts the error; its own frames are the best there is)
  defp dbg_stack do
    {:current_stacktrace, st} = Process.info(self(), :current_stacktrace)
    Exception.format_stacktrace(Enum.slice(st, 2, 8))
  end

  defp exc(c, m), do: %Obj{class: c, ivars: %{__message: m}}

  def to_s(s, _env) when is_binary(s), do: s

  def to_s(v, env) do
    case call(v, "to_s", [], nil, nil, env) do
      s when is_binary(s) -> s
      # a String subclass's to_s is itself (SafeBuffer)
      %Obj{ivars: %{__value__: s}} when is_binary(s) -> s
      # (a to_s that doesn't answer a String: Ruby's own for the object)
      _ when is_struct(v, Obj) -> "#<#{Values.shown_class(v.class)}>"
      _ -> inspect_value(v, env)
    end
  end

  def inspect_value(v, env) do
    case call(v, "inspect", [], nil, nil, env) do
      s when is_binary(s) -> s
      other -> to_s(other, env)
    end
  end

  def compare(a, b, _env) when is_number(a) and is_number(b), do: cmp3(a, b)
  def compare(a, a, _env) when a in [:infinity, :neg_infinity], do: 0
  def compare(:infinity, b, _env) when is_number(b) or b == :neg_infinity, do: 1
  def compare(:neg_infinity, b, _env) when is_number(b) or b == :infinity, do: -1
  def compare(a, :infinity, _env) when is_number(a), do: -1
  def compare(a, :neg_infinity, _env) when is_number(a), do: 1
  def compare(a, b, _env) when is_binary(a) and is_binary(b), do: cmp3(a, b)
  def compare({:sym, a}, {:sym, b}, _env), do: cmp3(a, b)

  def compare(a, %Obj{ivars: %{__value__: b}}, env) when is_list(a) and is_list(b), do: compare(a, b, env)

  def compare(a, b, env) when is_list(a) and is_list(b) do
    Enum.zip(a, b)
    |> Enum.reduce_while(0, fn {x, y}, _ ->
      case compare(x, y, env) do
        0 -> {:cont, 0}
        c -> {:halt, c}
      end
    end)
    |> case do
      0 -> cmp3(length(a), length(b))
      c -> c
    end
  end

  def compare(a, b, env) do
    case call(a, "<=>", [b], nil, nil, env) do
      c when is_integer(c) ->
        c

      _ ->
        RubyError.raise!(
          "ArgumentError",
          "comparison of #{Values.class_of(a)} with #{Builtins.compared(b, env)} failed: comparator returned nil"
        )
    end
  end

  defp cmp3(a, b) when a < b, do: -1
  defp cmp3(a, b) when a > b, do: 1
  defp cmp3(_, _), do: 0

  @every_value ~w(inspect to_s == class is_a? nil? then yield_self __rubeam_tap tap with method respond_to? send public_send object_id instance_variables
                  instance_variable_get frozen? freeze dup clone hash eql? equal? !=  ! instance_of? kind_of? itself display)

  @doc "methods every value answers (respond_to?), whatever its class"
  def every_value, do: @every_value

  def responds?(v, name, env) do
    user_method(v, name, env.program, false) != nil or name in @every_value or builtin_responds?(v, name, env)
  end

  # builtin values (and the value of `class X < Hash` instances): CRuby's method tables
  defp builtin_responds?(%Obj{ivars: %{__value__: inner}}, name, env), do: builtin_responds?(inner, name, env)
  defp builtin_responds?(%Obj{} = o, name, env) do
    (RuBEAM.MethodTables.exception?(name) and Values.is_a?(o, "Exception", env.program)) or
      Enum.any?(RuBEAM.MethodTables.exceptions_with(name), &Values.is_a?(o, &1, env.program)) or
      # (what the class includes: a relation's `map`)
      (RuBEAM.MethodTables.responds?("Enumerable", name) and Values.is_a?(o, "Enumerable", env.program)) or
      (name in ~w(< <= > >= between? clamp) and Values.is_a?(o, "Comparable", env.program))
  end

  defp builtin_responds?(v, name, _env), do: RuBEAM.MethodTables.responds?(Values.class_of(v), name) == true
end
