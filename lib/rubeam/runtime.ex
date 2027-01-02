defmodule RuBEAM.Runtime do
  require RuBEAM.PD, as: PD
  @moduledoc """
  Support functions for compiled RuBEAM code. Fast paths live in the generated
  code itself; everything here is the slow/generic path, and it reuses the
  interpreter's core library so compiled and interpreted programs behave the same.
  """
  @object_changers ~w(set_backtrace instance_variable_set remove_instance_variable instance_eval instance_exec)
  alias RuBEAM.{Builtins, Obj, RubyError, Values}
  alias RuBEAM.Interpreter, as: I

  # --- dispatch ----------------------------------------------------------
  # What a call site does when the compiler can't tell the receiver's class.
  # Functions, not code written out at each site: calls are most of a program,
  # and the branches tripled the size of each.

  @doc "a method name only builtins have, and methods defined at run time"
  def core_call(r, name, args, blk, env) when is_binary(r) do
    case core_dyn(env, r, name) do
      nil -> Builtins.str_call(r, name, args, blk, env)
      e -> call_dyn(env, r, e, args, nil, blk)
    end
  end

  def core_call(r, name, args, blk, env) when is_list(r) do
    case core_dyn(env, r, name) do
      nil -> Builtins.arr_call(r, name, args, blk, env)
      e -> call_dyn(env, r, e, args, nil, blk)
    end
  end
  # (nor any compiled class: only a method defined at run time can answer
  # before the builtin)
  def core_call(%Obj{mod: m} = r, name, args, blk, env) when m != nil, do: static_rest(env, r, name, args, nil, blk)

  def core_call({:class, _} = r, name, args, blk, env) do
    if is_map_key(:persistent_term.get({:rubeam_dyn_names, env.program.main}, %{}), name),
      do: call(env, r, name, args, nil, blk),
      else: I.no_user_method(r, name, args, nil, blk, env)
  end

  def core_call(r, name, args, blk, env), do: value_call(r, name, args, nil, blk, env)

  @doc """
  core_call with the name's atom, which the compiler knows: Builtins then
  skips turning the name into one (binary_to_existing_atom, ~35 ns a call)
  """
  def core_call(r, ma, name, args, blk, env) when is_binary(r) do
    case core_dyn(env, r, name) do
      nil -> Builtins.str_call(r, ma, name, args, blk, env)
      e -> call_dyn(env, r, e, args, nil, blk)
    end
  end

  def core_call(r, ma, name, args, blk, env) when is_list(r) do
    case core_dyn(env, r, name) do
      nil -> Builtins.arr_call(r, ma, name, args, blk, env)
      e -> call_dyn(env, r, e, args, nil, blk)
    end
  end

  def core_call({:mhash, _, _} = r, ma, name, args, blk, env) do
    case core_dyn(env, r, name) do
      nil -> Builtins.call(r, ma, name, args, blk, env)
      e -> call_dyn(env, r, e, args, nil, blk)
    end
  end

  def core_call({:hash, _} = r, ma, name, args, blk, env) do
    case core_dyn(env, r, name) do
      nil -> Builtins.hsh_call(r, ma, name, args, blk, env)
      e -> call_dyn(env, r, e, args, nil, blk)
    end
  end

  # (an object of a compiled class, with a name none of its compiled methods
  # has: a method defined at run time, an ActiveRecord attribute's reader, else
  # the builtin)
  def core_call(%Obj{mod: m} = r, ma, name, args, blk, %{program: %{main: main} = program} = env) when m != nil and is_atom(ma) and ma != nil do
    found =
      cached_method({:rubeam_dc, m, ma}, fn ->
        if is_map_key(:persistent_term.get({:rubeam_dyn_names, main}, %{}), name), do: I.user_method(r, name, program, false)
      end)

    if found, do: I.invoke_value(found, r, args, nil, blk, env), else: I.no_user_method(r, name, args, nil, blk, env)
  end

  def core_call(%Obj{mod: m} = r, _ma, name, args, blk, env) when m != nil, do: static_rest(env, r, name, args, nil, blk)
  # (`Process.clock_gettime(…)`: the builtin, unless a method was defined at run time)
  def core_call({:class, c} = r, ma, name, args, blk, env) do
    cond do
      is_map_key(:persistent_term.get({:rubeam_dyn_names, env.program.main}, %{}), name) -> call(env, r, name, args, nil, blk)
      # (or the class's own method_missing, after the builtins)
      name in ["new", "__orig_new"] or I.class_method_missing?(c, env.program) -> I.no_user_method(r, name, args, nil, blk, env)
      true -> Builtins.call(r, ma, name, args, blk, env)
    end
  end

  def core_call(r, ma, name, args, blk, env) do
    case core_dyn(env, r, name) do
      nil -> Builtins.call(r, ma, name, args, blk, env)
      e -> call_dyn(env, r, e, args, nil, blk)
    end
  end

  # What the method cache answers for a compiled class's objects and a name,
  # kept in this process under the class's module and the name's atom (cheap
  # to hash, where the cache's own key holds both as strings) for as long as
  # the cache's version holds: a method defined at run time 196 -> 93 ns a
  # call (class_eval), 166 -> 67 ns (define_method)
  defp cached_method(k, find) do
    v = RuBEAM.MethodCache.version()

    case :erlang.get(k) do
      {^v, found} ->
        found

      _ ->
        found = find.()
        # (a name from outside, in a process that lives: RuBEAM.MethodCache.keep?)
        if not match?({:rubeam_resp, _, _}, k) or RuBEAM.MethodCache.keep?(elem(k, 2), found), do: :erlang.put(k, {v, found})
        found
    end
  end

  @doc "core_call for a name that's also a class method's or an attr_writer's"
  def core_call_any(r, name, args, blk, env) when is_binary(r), do: Builtins.str_call(r, name, args, blk, env)
  def core_call_any(r, name, args, blk, env) when is_list(r), do: Builtins.arr_call(r, name, args, blk, env)
  def core_call_any(r, name, args, blk, env), do: value_call(r, name, args, nil, blk, env)

  # (no core class has a method of the program's by this name: nothing to look
  # for before the builtin one)
  defp value_call(%Obj{} = r, name, args, kw, blk, env), do: call(env, r, name, args, kw, blk)
  defp value_call({:class, _} = r, name, args, kw, blk, env), do: call(env, r, name, args, kw, blk)
  defp value_call(r, name, args, kw, blk, env) do
    case core_dyn(env, r, name) do
      nil -> builtin_kw(r, name, args, kw, blk, env)
      e -> call_dyn(env, r, e, args, kw, blk)
    end
  end

  # A chain of adds, `x.items << a << b` (Mutation.chain_of_adds): can what the first returned be added to in place?
  def adds_to?({:sym, _}), do: false
  def adds_to?(r), do: is_list(r) or is_binary(r) or is_map(r) or is_tuple(r)

  @doc "r was x when the next argument was computed. Is there still something of its kind in x's place?"
  def adds_on_still?(r, x), do: Values.class_of(r) == Values.class_of(x)

  @doc """
  An add to x returned r, which isn't x, and the next one in the chain changed r. When it's what x keeps
  (`def <<(v) = @list << v`), Ruby changes it there; r is a copy.
  """
  def adds_kept!(env, r, x, name) do
    if adds_to?(r) and kept_in?(r, state(env, x), 3), do: adds_lost!(r, name)
  end

  def adds_lost!(r, name) do
    if is_list(r) or is_binary(r) or is_map(r) or is_tuple(r),
      do: RubyError.raise!("ImmutableError", "can't call '#{name}' on what the call before it returned: it's a copy of what the object keeps, " <>
                             "which wouldn't change. Write the calls as separate statements, or return self from the first")
  end

  defp state(_, %Obj{ivars: iv}), do: Map.values(RuBEAM.Holder.state(iv))
  # (looks through all the persistent terms: only for an add that was made on a copy)
  defp state(%{program: %{main: main}}, {:class, c}), do: for({{:rubeam_civar, ^main, ^c, _}, v} <- :persistent_term.get(), do: v)
  defp state(_, _), do: []

  # (`@kids << c; c`: in a list of its, too)
  defp kept_in?(r, kept, depth) do
    Enum.any?(kept, fn
      ^r -> true
      l when is_list(l) and depth > 1 -> kept_in?(r, l, depth - 1)
      %Obj{ivars: iv} when depth > 1 -> kept_in?(r, Map.values(RuBEAM.Holder.state(iv)), depth - 1)
      h when is_tuple(h) and elem(h, 0) in [:hash, :dhash, :mhash] and depth > 1 -> kept_in?(r, for([_, v] <- Values.to_list(h), do: v), depth - 1)
      _ -> false
    end)
  end

  @doc """
  Can the element `x[arg]` or the attribute `x.name` be set, so that reading it again gives the same? For an attribute,
  arg: the classes whose `name` answers with a variable of theirs (`def self.list = @list ||= []`: `{:class, c}`).
  """
  def keeps?(_env, x, "[]", i) when is_list(x), do: is_integer(i)
  def keeps?(_env, x, "[]", _) when is_tuple(x) and elem(x, 0) in [:hash, :dhash, :mhash], do: true
  def keeps?(env, %Obj{} = x, "[]", i), do: not match?({:range, _, _, _}, i) and respond_to(env, x, "[]=") == true
  def keeps?(env, {:class, _} = c, "[]", _), do: respond_to(env, c, "[]=") == true
  def keeps?(_env, _, "[]", _), do: false

  def keeps?(%{program: program} = env, x, name, memo) do
    # (the reader that runs: a subclass's own, which computes something, may hide an attribute's)
    has? = fn a, name -> (k = program.classes[a]) != nil and (is_map_key(k.methods, name) or attr?(k, name)) end
    all = if(match?({:class, _}, x), do: [], else: Values.ancestors(Values.class_of(x), program))

    case Enum.find(all, &has?.(&1, name)) do
      nil -> class_keeps?(env, x, memo) or respond_to(env, x, name <> "=") == true
      a -> attr?(program.classes[a], name) or a in memo or has?.(a, name <> "=")
    end
  end

  defp class_keeps?(env, {:class, c}, memo), do: Enum.any?(Values.ancestors(c, env.program), &({:class, &1} in memo))
  defp class_keeps?(_, _, _), do: false

  defp attr?(%{attrs: [_ | _] = attrs}, name), do: Enum.any?(attrs, fn {a, kind} -> a == name and kind != :writer end)
  defp attr?(_, _), do: false

  @doc """
  `x.respond_to?(:name)` (Compiler): for an object, what its class's table
  answers, with whether the class defines respond_to? or respond_to_missing?
  itself, is one MethodCache entry, shared by every process (0.8 -> 0.1 us).
  """
  def respond_to(%{program: %{main: _} = program} = env, %Obj{mod: m} = r, name) when m != nil do
    # (kept in this process too, under the class's module: cached_method)
    found =
      cached_method({:rubeam_resp, m, name}, fn ->
        RuBEAM.MethodCache.method(program, {:responds, RuBEAM.Values.class_of(r), name}, name, fn -> responds_entry(env, r, name) end)
      end)

    case found do
      true -> true
      false -> false
      :missing -> RuBEAM.Values.truthy(call(env, r, "respond_to_missing?", [{:sym, name}, false], nil, nil))
      :own -> call(env, r, "respond_to?", [{:sym, name}], nil, nil)
    end
  end

  # (a class or module: what the call answers follows from the class table too,
  # unless the class has a method of its own for it: 0.5-0.7 -> 0.1 us)
  def respond_to(%{program: %{main: _} = program} = env, {:class, c} = r, name) do
    ask = fn -> call(env, r, "respond_to?", [{:sym, name}], nil, nil) end

    found =
      RuBEAM.MethodCache.method(program, {:class_responds, c, name}, name, fn ->
        if Enum.any?(["respond_to?", "respond_to_missing?"], &(I.user_method(r, &1, program, false) != nil)), do: :own, else: Values.truthy(ask.())
      end)

    if found == :own, do: ask.(), else: found
  end

  def respond_to(env, r, name), do: call(env, r, "respond_to?", [{:sym, name}], nil, nil)

  @doc """
  respond_to with the compiler's answers for core values (Compiler.core_answers),
  used unless a core class changed at run time: 0.38 -> 0.0x us for a String.
  """
  def respond_to(env, %Obj{mod: m} = r, name, _answers) when m != nil, do: respond_to(env, r, name)

  def respond_to(env, r, name, answers) do
    k =
      cond do
        is_binary(r) -> "String"
        is_list(r) -> "Array"
        is_integer(r) -> "Integer"
        is_float(r) -> "Float"
        r == nil -> "NilClass"
        r == true -> "TrueClass"
        r == false -> "FalseClass"
        is_tuple(r) and tuple_size(r) == 2 and elem(r, 0) in [:hash, :sym] -> if(elem(r, 0) == :hash, do: "Hash", else: "Symbol")
        is_tuple(r) and tuple_size(r) == 3 and elem(r, 0) == :mhash -> "Hash"
        true -> nil
      end

    case k && :erlang.map_get(k, answers) do
      a when is_boolean(a) -> if core_changed?(env.program.main), do: respond_to(env, r, name), else: a
      _ -> respond_to(env, r, name)
    end
  end

  # (a core class, or one every value has, given a method or a module at run time)
  @core_classes ~w(String Array Hash Integer Float Symbol NilClass TrueClass FalseClass Object Kernel BasicObject Comparable Enumerable Numeric)
  def core_changed?(main), do: RuBEAM.CoreChanged.Mains.changed?(main)

  defp core_change(main, c, what) do
    if c in @core_classes do
      if :persistent_term.get(:rubeam_booted, false) and System.get_env("RUBEAM_STRICT") != "0",
        do: RubyError.raise!("RuntimeError",
              "#{what} after the app booted: core classes (#{Enum.join(@core_classes, ", ")}) are closed once it serves, " <>
                "as compiled code relies on what they answer. Do it at boot (a class body or an initializer), " <>
                "or run with RUBEAM_STRICT=0.")

      if not core_changed?(main), do: :global.trans({RuBEAM.CoreChanged, self()}, fn -> core_changed?(main) or RuBEAM.CoreChanged.mark(main) end)
    end
  end

  @doc """
  Strict mode: called when the server starts. From then on a method defined in,
  or a module included into, a core class (or Object, Kernel…) raises, so what
  the compiler decided about them (Compiler.core_answers) holds for every
  request. RUBEAM_STRICT=0 turns it off.
  """
  def boot_done, do: if(not :persistent_term.get(:rubeam_booted, false), do: :persistent_term.put(:rubeam_booted, true))
  @doc "the server stopped: core classes open again (a script may serve, then go on)"
  def boot_undone, do: if(:persistent_term.get(:rubeam_booted, false), do: :persistent_term.erase(:rubeam_booted))

  defp responds_entry(env, r, name) do
    cond do
      I.user_method(r, "respond_to?", env.program, false) != nil -> :own
      I.responds?(r, name, env) and not I.private?(r, name, env.program) -> true
      I.user_method(r, "respond_to_missing?", env.program, false) != nil -> :missing
      true -> false
    end
  end

  @doc "a method name some of the program's classes have (as `fun` in their modules)"
  def obj_call(%Obj{mod: m} = r, fun, _name, args, kw, blk, _env) when m != nil, do: apply(m, fun, [r, args, kw, blk])
  def obj_call(r, _fun, name, args, kw, blk, env), do: call(env, r, name, args, kw, blk)

  @doc "obj_call for a name the program gives no core class"
  def obj_value_call(%Obj{mod: m} = r, fun, _name, args, kw, blk, _env) when m != nil, do: apply(m, fun, [r, args, kw, blk])
  def obj_value_call(r, _fun, name, args, kw, blk, env), do: value_call(r, name, args, kw, blk, env)

  @doc """
  mcall for a name the program gives no core class. `mut?`: whether a builtin
  value's method of this name may change it. (Programs have classes whose `[]`
  or `size` does, so half of these calls are `hash[key]` and the like.)
  """
  def obj_value_mcall(%Obj{mod: m} = r, fun, _ma, _name, args, kw, blk, _pos, _mut?, _env) when m != nil, do: apply(m, fun, [r, args, kw, blk])

  # (Hash#[] and Array#[] can't be redefined: RuBEAM.Sealed)
  def obj_value_mcall({:io, _} = r, _fun, :read, name, [_, _] = args, kw, blk, pos, _mut?, env), do: mcall(env, r, name, args, kw, blk, pos)

  def obj_value_mcall({:hash, p} = r, _fun, :"[]", _, [k] = args, nil, nil, pos, _mut?, _env) do
    v =
      case Values.h_find(p, k) do
        {_, v} -> v
        nil -> nil
      end

    {v, r, outs(pos, args)}
  end

  def obj_value_mcall({:hash, p} = r, _fun, ma, _, [k] = args, nil, nil, pos, _mut?, _env) when ma in [:key?, :has_key?, :include?, :member?],
    do: {Values.h_key?(p, k), r, outs(pos, args)}

  def obj_value_mcall({:hash, p} = r, _fun, ma, _, [], nil, nil, pos, _mut?, _env) when ma in [:size, :length], do: {length(p), r, outs(pos, [])}
  def obj_value_mcall({:hash, p} = r, _fun, :empty?, _, [], nil, nil, pos, _mut?, _env), do: {p == [], r, outs(pos, [])}

  def obj_value_mcall({:mhash, _, _} = r, _fun, :"[]", _, [k] = args, nil, nil, pos, _mut?, _env),
    do: {(case Values.mh_get(r, k) do {:ok, v} -> v; _ -> nil end), r, outs(pos, args)}

  def obj_value_mcall({:mhash, _, _} = r, _fun, ma, _, [k] = args, nil, nil, pos, _mut?, _env) when ma in [:key?, :has_key?, :include?, :member?],
    do: {Values.mh_get(r, k) != :error, r, outs(pos, args)}

  def obj_value_mcall(r, _fun, :"[]", _, [i] = args, nil, nil, pos, _mut?, _env) when is_list(r) and is_integer(i),
    do: {list_at(r, i), r, outs(pos, args)}

  def obj_value_mcall(r, _fun, ma, _, [], nil, nil, pos, _mut?, _env) when is_list(r) and ma in [:size, :length], do: {length(r), r, outs(pos, [])}
  def obj_value_mcall(r, _fun, :empty?, _, [], nil, nil, pos, _mut?, _env) when is_list(r), do: {r == [], r, outs(pos, [])}

  # (the busiest of what's left on core values, all sealed)
  def obj_value_mcall({:hash, p}, _fun, :"[]=", _, [k, v] = args, nil, nil, pos, true, _env), do: {v, Values.mh({:hash, Values.h_put(p, k, v)}), outs(pos, args)}
  def obj_value_mcall({:mhash, _, _} = r, _fun, :"[]=", _, [k, v] = args, nil, nil, pos, true, _env), do: {v, Values.mh_put(r, k, v), outs(pos, args)}
  def obj_value_mcall([x | _] = r, _fun, :first, _, [], nil, nil, pos, _mut?, _env), do: {x, r, outs(pos, [])}
  def obj_value_mcall(r, _fun, :empty?, _, [], nil, nil, pos, _mut?, _env) when is_binary(r), do: {r == "", r, outs(pos, [])}
  def obj_value_mcall({:sym, s} = r, _fun, :name, _, [], nil, nil, pos, _mut?, _env) when is_binary(s), do: {s, r, outs(pos, [])}
  def obj_value_mcall({:sym, _} = r, _fun, :to_sym, _, [], nil, nil, pos, _mut?, _env), do: {r, r, outs(pos, [])}

  def obj_value_mcall({:class, _} = r, _fun, ma, name, args, kw, blk, pos, _mut?, env), do: class_mcall(env, r, ma, name, args, kw, blk, pos)

  def obj_value_mcall(r, _fun, _ma, name, args, kw, blk, pos, _mut?, env) when is_struct(r, Obj),
    do: mcall(env, r, name, args, kw, blk, pos)

  # (a core value: a method a core class got at run time, `Array.define_method(:none?)`,
  # comes first, as on the other call paths; it's called as a read)
  # (the check inline, not core_dyn_call: this runs a few hundred times a request)
  # (a name some class's method mutates by, called on an Array, String or
  # Hash it doesn't mutate: the core class's own dispatch, as a plain call
  # takes. Builtins.call finds the class first: `xs.any?` 94 -> 22 ns)
  def obj_value_mcall(r, _fun, ma, name, args, kw, blk, pos, false, env)
      when (is_list(r) or is_binary(r) or (is_tuple(r) and tuple_size(r) == 2 and elem(r, 0) == :hash) or
              (is_tuple(r) and tuple_size(r) == 3 and elem(r, 0) == :mhash)) and
             ma not in [:send, :public_send, :__send__],
      do: {core_call(r, ma, name, wk(args, kw), blk, env), r, outs(pos, args)}

  def obj_value_mcall(r, _fun, ma, name, args, kw, blk, pos, mut?, env) do
    case RuBEAM.CoreChanged.Mains.changed?(env.program.main) and core_dyn_send(env, r, name, args) do
      {e, dargs} -> {call_dyn(env, r, e, dargs, kw, blk), r, outs(pos, args)}
      _ when mut? -> builtin_mcall(env, r, ma, name, args, kw, blk, outs(pos, args))
      _ -> {builtin_kw(r, ma, name, args, kw, blk, env), r, outs(pos, args)}
    end
  end

  # Interpreter.with_kw without the call when there are no keywords (most calls)
  @compile {:inline, wk: 2}
  defp wk(args, nil), do: args
  defp wk(args, kw), do: I.with_kw(args, kw)

  # a builtin method takes keywords as a Hash after the others; the object's own
  # method_missing, called for a name nothing has, as keywords
  defp builtin_kw(r, ma, name, args, nil, blk, env), do: Builtins.call(r, ma, name, args, blk, env)
  defp builtin_kw({:method, _, _} = r, _ma, name, args, kw, blk, env), do: builtin_kw(r, name, args, kw, blk, env)

  defp builtin_kw(r, ma, name, args, kw, blk, env) do
    if mm = kw_missing(r, name, kw, env),
      do: I.invoke_value(mm, r, [{:sym, name} | args], kw, blk, env),
      else: Builtins.call(r, ma, name, wk(args, kw), blk, env)
  end

  # (`method(:x).call(1, k: 2)`: keywords to the method too)
  def builtin_kw({:method, r, n}, name, args, [_ | _] = kw, blk, env) when name in ["call", "()", "[]", "===", "yield"], do: send_call(env, r, n, args, kw, blk)
  def builtin_kw(r, name, args, nil, blk, env), do: Builtins.call(r, name, args, blk, env)

  def builtin_kw(r, name, args, kw, blk, env) do
    if mm = kw_missing(r, name, kw, env),
      do: I.invoke_value(mm, r, [{:sym, name} | args], kw, blk, env),
      else: Builtins.call(r, name, wk(args, kw), blk, env)
  end

  defp kw_missing(%Obj{} = r, name, [_ | _], env) when name != "method_missing", do: if(missing?(env, r, name), do: I.user_method(r, "method_missing", env.program, true))
  defp kw_missing(_, _, _, _), do: nil

  # (the positions a call hands back: mostly the first few, as a list literal)
  defp outs([], _), do: []
  defp outs([0], [a | _]), do: [a]
  defp outs([0, 1], [a, b | _]), do: [a, b]
  defp outs([0, 1, 2], [a, b, c | _]), do: [a, b, c]
  defp outs([0], []), do: [nil]
  defp outs([0, 1], [a]), do: [a, nil]
  defp outs([0, 1], []), do: [nil, nil]
  defp outs([0, 1, 2], [a, b]), do: [a, b, nil]
  defp outs([0, 1, 2], [a]), do: [a, nil, nil]
  defp outs([0, 1, 2], []), do: [nil, nil, nil]
  # (fewer arguments than the name's positions: `[0, 1, 2]` for a call with one)
  defp outs([i | _] = pos, args) when i >= 0, do: outs_walk(pos, args, 0, args)
  defp outs([i | rest], args), do: [list_at(args, i) | outs(rest, args)]

  # positions ascending from j, args from the j-th on: one pass over both
  defp outs_walk([], _, _, _), do: []
  defp outs_walk([j | rest], [a | t], j, all), do: [a | outs_walk(rest, t, j + 1, all)]
  defp outs_walk([i | _] = pos, [_ | t], j, all) when i > j, do: outs_walk(pos, t, j + 1, all)
  defp outs_walk([i | rest], [], j, all) when i >= j, do: [nil | outs_walk(rest, [], j, all)]
  # (not ascending)
  defp outs_walk(pos, _, _, all), do: Enum.map(pos, &list_at(all, &1))

  @doc "Array#fetch(i, default)"
  def list_fetch(l, i, d) when i < 0 do
    n = length(l)
    if i + n >= 0, do: :lists.nth(i + n + 1, l), else: d
  end

  def list_fetch([x | _], 0, _), do: x
  def list_fetch([_ | t], i, d), do: list_fetch(t, i - 1, d)
  def list_fetch([], _, d), do: d

  def list_at(l, i) when i < 0 do
    n = length(l)
    if i + n >= 0, do: :lists.nth(i + n + 1, l), else: nil
  end

  def list_at([x | _], 0), do: x
  def list_at([_ | t], i), do: list_at(t, i - 1)
  def list_at([], _), do: nil

  @doc """
  Has a class's module this method? The VM says no of a module that isn't loaded
  yet (RuBEAM.Cache), so such a no is asked again.
  """
  def exported?(m, fun) do
    :erlang.function_exported(m, fun, 4) or
      (not :erlang.module_loaded(m) and Code.ensure_loaded?(m) and :erlang.function_exported(m, fun, 4)) or
      left_out?(m, fun) or
      # (the whole class has taken a slim one's place since the first question)
      :erlang.function_exported(m, fun, 4)
  end

  # by a slim class (RuBEAM.Cold)
  defp left_out?(m, fun) do
    :erlang.function_exported(m, :__left_out__, 1) and
      try do
        m.__left_out__(fun)
      rescue
        # (the whole one has none)
        UndefinedFunctionError -> false
      end
  end

  @doc "one Object has too (`==`, `is_a?`, `class`): most classes don't define it"
  def obj_core_call(%Obj{mod: m} = r, fun, name, args, kw, blk, env) when m != nil do
    if exported?(m, fun),
      do: apply(m, fun, [r, args, kw, blk]),
      else: obj_builtin(env, r, name, args, kw, blk)
  end

  # (a class is equal only to itself: RuBEAM.Sealed)
  def obj_core_call({:class, _} = r, _fun, "==", [x], nil, nil, _env), do: r == x
  def obj_core_call({:class, _} = r, _fun, "!=", [x], nil, nil, _env), do: r != x
  def obj_core_call({:class, _} = r, _fun, "equal?", [x], nil, nil, _env), do: r == x
  def obj_core_call(r, _fun, "to_s", [], nil, nil, _env) when is_binary(r), do: r
  def obj_core_call({:sym, s}, _fun, "to_s", [], nil, nil, _env) when is_binary(s), do: s
  def obj_core_call(r, _fun, name, args, kw, blk, env), do: call(env, r, name, args, kw, blk)

  def call(env, %Obj{mod: m} = r, name, args, kw, blk) when m != nil, do: I.call(r, name, args, kw, blk, env)
  # (sealed: RuBEAM.Sealed)
  def call(_env, {:class, _} = r, op, [x], nil, nil) when op in ["==", "equal?"], do: r == x
  def call(_env, {:class, _} = r, "!=", [x], nil, nil), do: r != x
  def call(env, {:class, _} = r, "superclass", [], nil, nil), do: Builtins.call(r, "superclass", [], nil, env)
  def call(env, {:class, _} = r, name, args, kw, blk), do: I.call(r, name, args, kw, blk, env)
  def call(env, r, name, args, kw, blk) do
    case core_dyn_call(env, r, name, args) do
      nil ->
        case ext(env, r, name) do
          nil -> builtin_kw(r, name, args, kw, blk, env)
          {mod, f, _} -> apply(mod, f, [r, args, kw, blk])
        end

      {e, args} ->
        call_dyn(env, r, e, args, kw, blk)
    end
  end

  @doc "call/6 with the name's atom, from the compiler (see core_call/6)"
  # (sealed, and the busiest on core values: nothing of the program's to look for)
  def call(_env, r, :to_s, _name, [], nil, nil) when is_binary(r), do: r
  def call(_env, {:sym, s}, :to_s, _name, [], nil, nil) when is_binary(s), do: s
  def call(_env, {:hash, p}, :"[]", _name, [k], nil, nil), do: (case Values.h_find(p, k) do {_, v} -> v; nil -> nil end)
  def call(_env, {:mhash, _, _} = r, :"[]", _name, [k], nil, nil), do: (case Values.mh_get(r, k) do {:ok, v} -> v; _ -> nil end)

  def call(env, %Obj{mod: m} = r, ma, name, args, kw, blk) when m != nil and is_atom(ma) and ma != nil and is_map_key(env.program, :main) do
    case cached_method({:rubeam_dm_obj, m, ma}, fn -> I.user_method(r, name, env.program, false) end) do
      nil -> no_user_builtin(env, r, ma, name, args, kw, blk)
      found -> I.invoke_value(found, r, args, kw, blk, env)
    end
  end

  def call(env, %Obj{mod: m} = r, _ma, name, args, kw, blk) when m != nil, do: I.call(r, name, args, kw, blk, env)
  def call(env, {:class, _} = r, _ma, name, args, kw, blk), do: call(env, r, name, args, kw, blk)

  def call(env, r, ma, name, args, kw, blk) do
    case core_dyn_call(env, r, name, args) do
      nil ->
        case ext(env, r, name) do
          nil -> builtin_kw(r, ma, name, args, kw, blk, env)
          {mod, f, _} -> apply(mod, f, [r, args, kw, blk])
        end

      {e, args} ->
        call_dyn(env, r, e, args, kw, blk)
    end
  end

  @doc """
  call/7 for a name no core class has a compiled method of (the compiler knows
  them all: Compiler.ext_names), so there's no extension to look for
  """
  def call_plain(env, %Obj{mod: m} = r, _ma, name, args, kw, blk) when m != nil, do: I.call(r, name, args, kw, blk, env)
  # (sealed, as in call/7)
  def call_plain(_env, {:hash, p}, :"[]", _name, [k], nil, nil), do: (case Values.h_find(p, k) do {_, v} -> v; nil -> nil end)
  def call_plain(_env, {:mhash, _, _} = r, :"[]", _name, [k], nil, nil), do: (case Values.mh_get(r, k) do {:ok, v} -> v; _ -> nil end)
  def call_plain(env, {:class, _} = r, _ma, name, args, kw, blk), do: call(env, r, name, args, kw, blk)

  def call_plain(env, r, ma, name, args, kw, blk) do
    case core_dyn_call(env, r, name, args) do
      nil -> builtin_kw(r, ma, name, args, kw, blk, env)
      {e, args} -> call_dyn(env, r, e, args, kw, blk)
    end
  end

  # core_dyn for a call, and for the method a send names: {entry, its args} or nil
  defp core_dyn_call(%{program: %{main: main}} = env, r, name, args) do
    if RuBEAM.CoreChanged.Mains.changed?(main), do: core_dyn_send(env, r, name, args)
  end

  defp core_dyn_call(_env, _r, _name, _args), do: nil

  defp core_dyn_send(env, r, name, args) do
    case core_dyn(env, r, name) do
      nil when name in ["send", "public_send", "__send__"] ->
        case args do
          [{:sym, m} | rest] -> with e when e != nil <- core_dyn(env, r, m), do: {e, rest}
          [m | rest] when is_binary(m) -> with e when e != nil <- core_dyn(env, r, m), do: {e, rest}
          _ -> nil
        end

      nil -> nil
      e -> {e, args}
    end
  end

  # `String.define_method(:shout) { … }`: a method a core class (or a module it
  # includes, Object, Kernel) got at run time, defined after the compiled code
  # and so ahead of it. Only looked for once a core class has changed since
  # compiling (core_changed?): Rails' boot changes none
  defp core_dyn(%{program: %{main: main} = program}, r, name) do
    if RuBEAM.CoreChanged.Mains.changed?(main) and is_map_key(:persistent_term.get({:rubeam_dyn_names, main}, %{}), name) do
      Enum.find_value(RuBEAM.Values.ancestors(RuBEAM.Values.class_of(r), program), fn c ->
        case dyn_method(program, c, name) do
          {:dynamic_in, _, e} -> e
          _ -> nil
        end
      end)
    end
  end

  defp core_dyn(_env, _r, _name), do: nil

  @doc "A method a reopened builtin class adds (`class String; def squish`), or nil"
  # (by name first: the class's table holds every name its ancestors added,
  # Object's included, and the class is found among 25 by comparing strings)
  def ext(%{program: %{ext_by_name: by}}, r, name) do
    case by do
      %{^name => cs} -> Map.get(cs, RuBEAM.Values.class_of(r))
      _ -> nil
    end
  end

  def ext(%{program: %{ext: ext}}, r, name) when map_size(ext) > 0 do
    case Map.get(ext, RuBEAM.Values.class_of(r)) do
      %{^name => m} -> m
      _ -> nil
    end
  end

  def ext(_env, _r, _name), do: nil

  # --- one object, two variables: a method and the block it was called with on
  # self (see Compiler.share_self). The box is the block's tuple of variables,
  # self last.
  def take_sbox(s) do
    case PD.delete(:rubeam_sbox) do
      {ref, ^s} -> ref
      _ -> nil
    end
  end

  def sbox_out(nil, _, _), do: nil

  def sbox_out(ref, s, pass?) do
    case PD.get(ref) do
      nil -> nil
      t ->
        PD.put(ref, put_elem(t, tuple_size(t) - 1, s))
        if pass?, do: PD.put(:rubeam_sbox, {ref, s})
    end
  end

  def sbox_in(nil, s), do: s

  def sbox_in(ref, s) do
    case PD.get(ref) do
      nil -> s
      t -> elem(t, tuple_size(t) - 1)
    end
  end

  def op(_env, "==", {:class, _} = a, b), do: a == b
  def op(_env, "!=", {:class, _} = a, b), do: a != b
  def op(env, "==", %Obj{mod: m} = a, b) when m != nil, do: call(env, a, :==, "==", [b], nil, nil)
  def op(env, op, a, b), do: call(env, a, op, [b], nil, nil)

  @doc "String#%'s argument: an Array is the list of values, anything else the one value"
  def fmt_args(b) when is_list(b), do: b
  def fmt_args(b), do: [b]

  # Call of a mutating method name (see RuBEAM.Mutation): returns
  # {value, new_receiver, [inout args]}. Receivers without such a user method
  # (builtins, classes lacking it) come back unchanged.
  def mcall(_env, %Obj{mod: m} = r, name, args, kw, blk, _pos) when m != nil,
    do: apply(m, String.to_atom("rb_" <> name), [r, args, kw, blk])

  def mcall(env, {:class, _} = r, name, args, kw, blk, pos), do: class_mcall(env, r, nil, name, args, kw, blk, pos)

  # `file.read(n, buffer)` fills the buffer. (The position is in the table when
  # StringIO is loaded, whose `read` does; Builtins raises otherwise)
  def mcall(env, {:io, _} = r, "read", [n, buf], _kw, _blk, pos) when buf != nil do
    if 1 in pos do
      out = call(env, r, "read", [n], nil, nil)
      {out, r, outs(pos, [n, out || ""])}
    else
      {call(env, r, "read", [n, buf], nil, nil), r, outs(pos, [n, buf])}
    end
  end

  # a user method's name (e.g. `delete`) called on a builtin value: the builtin
  # mutation (`@hash.delete(k)` inside a class that defines its own delete)
  def mcall(env, r, name, args, kw, blk, pos) when not is_struct(r, Obj) do
    outs = outs(pos, args)

    case ext(env, r, name) do
      nil -> builtin_mcall(env, r, Builtins.ma(name), name, args, kw, blk, outs)
      {mod, plain, mut} -> ext_mcall(env, mod, plain, mut, r, name, args, kw, blk, outs)
    end
  end

  # (a core class's object, `RuntimeError.new`: no module of its own to ask)
  def mcall(env, r, name, args, nil, blk, pos) when name in @object_changers do
    if I.user_method(r, name, env.program, true) do
      {call(env, r, name, args, nil, blk), r, outs(pos, args)}
    else
      {v, new} = value_super(env, r, name, args, nil, blk)
      {v, new, outs(pos, args)}
    end
  end

  def mcall(env, r, name, args, kw, blk, pos),
    do: {call(env, r, name, args, kw, blk), r, outs(pos, args)}

  # a method eval'd code calls that changes its receiver, by a name the program
  # didn't have as such when it was compiled (Compiler.late?)
  def late_mcall(env, %Obj{} = r, name, args, kw, blk, pos) do
    case I.user_method(r, name, env.program, true) do
      {:dynamic, {:fn, mod, fun, true}} ->
        {v, new, changed} = apply(mod, fun, [r, args, kw, blk])
        {v, new, outs(pos, given_back(args, mod, fun, changed))}

      {:dynamic, e} ->
        {v, new, _} = mutating_dyn(env, r, e, args, kw, blk)
        {v, new, outs(pos, args)}

      {:writer, iv} ->
        {hd(args), RuBEAM.Holder.put(r, iv, hd(args)), outs(pos, args)}

      _ ->
        {call(env, r, name, args, kw, blk), r, outs(pos, args)}
    end
  end

  def late_mcall(env, r, name, args, kw, blk, pos), do: mcall(env, r, name, args, kw, blk, pos)

  # the arguments, with those that a method eval'd from text gives back as it left them
  defp given_back(args, _, _, []), do: args

  defp given_back(args, mod, fun, changed) do
    n = length(args)
    at = if function_exported?(mod, :__rb_inout, 0), do: Map.get(mod.__rb_inout(), fun, []), else: []

    at
    |> Enum.zip(changed)
    |> Enum.reduce(args, fn {i, v}, args ->
      i = if i < 0, do: n + i, else: i
      if i in 0..(n - 1)//1, do: List.replace_at(args, i, v), else: args
    end)
  end

  defp class_mcall(env, {:class, c} = r, ma, name, args, kw, blk, pos) do
    # (what the lookup finds, cached as the function to call: RuBEAM.MethodCache)
    found =
      RuBEAM.MethodCache.method(env.program, {:mcall, c, ma || name}, name, fn ->
        case I.user_method(r, name, env.program, true) do
          {:compiled, mod, fun, _} ->
            # a singleton method's mutating entry (rs_x), or Module's instance
            # method (`class Module; def module_parent`) called on a class
            rs = String.to_atom("rs_" <> name)
            rb = String.to_atom("rb_" <> name)

            cond do
              exported?(mod, rs) -> {:mut, mod, rs}
              # (Object's, which may change its arguments: `Foo.fill(list)`)
              exported?(mod, String.to_atom("rb_" <> name <> "__plain")) -> {:mut, mod, rb}
              true -> {:plain, mod, fun}
            end

          # (none, private ones included: Interpreter.call would find none either)
          nil when name == "new" ->
            if mod = I.compiled_class(c, env), do: {:new, mod}, else: :none

          # (:builtin: nor has the class a method_missing, so there's no need to
          # look again each time: `klass.name` 314 -> 150 ns)
          nil ->
            if ma != nil and name not in ["new", "__orig_new", "method_missing"] and not I.class_method_missing?(c, env.program), do: :builtin, else: :none

          _ ->
            :call
        end
      end)

    case found do
      {:mut, mod, f} -> apply(mod, f, [r, args, kw, blk])
      {:plain, mod, f} -> {apply(mod, f, [r, args, kw, blk]), r, outs(pos, args)}
      {:new, mod} -> {apply(mod, :__new__, [args, kw, blk]), r, outs(pos, args)}
      :builtin -> {builtin_kw(r, ma, name, args, kw, blk, env), r, outs(pos, args)}
      :none -> {I.no_user_method(r, name, args, kw, blk, env), r, outs(pos, args)}
      _ -> {call(env, r, name, args, kw, blk), r, outs(pos, args)}
    end
  end

  @doc """
  obj_value_mcall for a name some core class has a compiled method of
  (ActiveSupport's `String#first`): on an Array it's still the builtin, reached
  as directly as a name none has (`xs.first` 174 -> 82 ns)
  """
  def ext_name_mcall(%Obj{mod: m} = r, fun, _ma, _name, args, kw, blk, _pos, _mut?, _env) when m != nil, do: apply(m, fun, [r, args, kw, blk])
  def ext_name_mcall({:class, _} = r, _fun, ma, name, args, kw, blk, pos, _mut?, env), do: class_mcall(env, r, ma, name, args, kw, blk, pos)
  def ext_name_mcall({:io, _} = r, _fun, _ma, name, args, kw, blk, pos, _mut?, env), do: mcall(env, r, name, args, kw, blk, pos)

  def ext_name_mcall(r, fun, ma, name, args, kw, blk, pos, mut?, env) do
    case ext(env, r, name) do
      nil -> obj_value_mcall(r, fun, ma, name, args, kw, blk, pos, mut?, env)
      {mod, plain, mut} -> ext_mcall(env, mod, plain, mut, r, name, args, kw, blk, outs(pos, args))
    end
  end

  @doc "mcall for a name Object has too (see obj_core_call)"
  def mcall_core(env, %Obj{mod: m} = r, name, args, kw, blk, pos) when m != nil do
    fun = String.to_atom("rb_" <> name)

    if exported?(m, fun),
      do: apply(m, fun, [r, args, kw, blk]),
      else: {obj_builtin(env, r, name, args, kw, blk), r, outs(pos, args)}
  end

  def mcall_core(env, r, name, args, kw, blk, pos), do: mcall(env, r, name, args, kw, blk, pos)

  # a reopened builtin's method under the mutating convention (`String#squish!`)
  defp ext_mcall(env, mod, plain, mut, r, name, args, kw, blk, outs) do
    if Map.has_key?(env.program.main.__mut__(), name) and exported?(mod, mut),
      do: apply(mod, mut, [r, args, kw, blk]),
      else: {apply(mod, plain, [r, args, kw, blk]), r, outs}
  end

  defp builtin_mcall(env, r, ma, name, args, kw, blk, outs) do
    case Builtins.mutate(r, ma, name, wk(args, kw), blk, env) do
      {ret, new} -> {ret, new, outs}
      :none -> {builtin_kw(r, ma, name, args, kw, blk, env), r, outs}
    end
  end

  # Fallback for a user-defined method name called on an object whose class lacks it.
  @doc "ENV: the OS environment as a Hash of strings"
  def os_env, do: {:hash, System.get_env() |> Enum.sort() |> Enum.map(fn {k, v} -> {k, v} end)}

  @doc "ENV after a change (`ENV[k] = v`, `ENV.delete(k)`): the difference goes to the OS environment"
  def os_env_write(new), do: os_env_write(os_env(), new)

  # (ENV is a large hash after a write: Values.mh)
  def os_env_write({:mhash, _, _} = o, n), do: os_env_write(Values.hn(o), n)
  def os_env_write(o, {:mhash, _, _} = n), do: os_env_write(o, Values.hn(n))

  # (against what it was read as: a variable another process sets meanwhile stays)
  def os_env_write({:hash, old}, {:hash, pairs}) do
    now = Map.new(old)
    new = Map.new(pairs, fn {k, v} -> {env_str(k), v && env_str(v)} end)
    for {k, _} <- now, not is_map_key(new, k), do: System.delete_env(k)
    for {k, v} <- new, Map.get(now, k) != v, do: if(v == nil, do: System.delete_env(k), else: System.put_env(k, v))
    :ok
  end

  defp env_str(s) when is_binary(s), do: s
  defp env_str(%Obj{ivars: %{__value__: s}}) when is_binary(s), do: s
  defp env_str(x), do: raise_error("TypeError", "no implicit conversion of #{RuBEAM.Values.shown_class(RuBEAM.Values.class_of(x))} into String")

  @doc """
  A class definition runs: Sub is among Super's subclasses, and
  `Super.inherited(Sub)` runs when Super (or what it extends) defines the hook.
  The first time only: `class Sub` again reopens it.
  """
  def class_defined(env, sup, name) do
    key = {:rubeam_class_defined, env.program[:main], name}

    if PD.get(key) != true do
      PD.put(key, true)

      if sup != nil and I.user_method({:class, sup}, "inherited", env.program, false) != nil,
        do: call(env, {:class, sup}, "inherited", [{:class, name}], nil, nil)
    end
  end

  def respond_to?(env, r, name, private?) do
    (private? and RuBEAM.MethodTables.kernel_private?(name)) or I.user_method(r, name, env.program, false) != nil or Builtins.call(r, "respond_to?", [{:sym, name}], nil, env) == true
  rescue
    _ -> false
  end

  @doc """
  Methods defined at load time under a computed name (`define_method(name) { }`
  in a class method run by a class-body DSL call): per class, name ->
  {hidden static method, captured locals}. Written while the program boots,
  read on dispatch misses (Interpreter.user_method).
  """
  def define_method(env, c, name, target, caps),
    do: put_dyn(env.program.main, c, method_name(name, env), {:target, target, caps})

  def method_name({:sym, n}, _env), do: n
  def method_name(n, _env) when is_binary(n), do: n
  def method_name(n, env), do: RubyError.raise!("TypeError", "#{I.inspect_value(n, env)} is not a symbol nor a string")

  # An object of a compiled class calls its module's functions directly, so a
  # method made at run time can't replace one the class inherits compiled (its
  # own are replaced: dispatch looks them up first). Ignoring it would run
  # the inherited one silently.
  # A class method is called directly by every compiled caller, the class's own
  # as well as an inherited one: none can be replaced.
  defp check_override!(main, c, name) do
    own = :persistent_term.get({:rubeam_own_methods, main}, nil)

    if String.ends_with?(c, ".singleton"),
      do: check_singleton!(own, String.replace_suffix(c, ".singleton", ""), name),
      else: check_instance!(own, c, name)
  end

  defp check_singleton!(own, c, name) do
    if compiled_singleton?(own, c, String.to_atom("rs_" <> name)) do
      RubyError.raise!("NotImplementedError",
        "#{c}.#{name} is defined at run time over the compiled one, which compiled code would still call: " <>
          "define it in the class's source (`def self.#{name}`, or a patch in shims/patches)")
    end

    :ok
  end

  # (a class's module has its own and what it extends, not what it inherits)
  defp compiled_singleton?(own, c, rs) do
    case own do
      %{^c => {m, _, sup}} -> (m != nil and exported?(m, rs)) or compiled_singleton?(own, sup, rs)
      _ -> false
    end
  end

  defp check_instance!(own_methods, c, name) do
    case own_methods do
      %{^c => {m, own, _}} when m != nil and not is_map_key(own, name) ->
        if exported?(m, String.to_atom("rb_" <> name)),
          do: RubyError.raise!("NotImplementedError",
                "#{c}##{name} is defined at run time over the compiled one #{c} inherits, which its objects would still call: " <>
                  "define it in the class's source (a patch in shims/patches)")

      _ ->
        :ok
    end
  end

  @doc """
  A class's (or anonymous module's) methods defined while the program boots,
  name -> entry:
    * {:target, hidden, captured} — a computed-name define_method block,
      compiled as the hidden method `hidden` taking `captured` first
    * {:block, block} — `define_method(name, &block)` with a block made elsewhere
    * {:fn, mod, fun, mutating?} — compiled from source text (RuBEAM.Eval)
  """
  def put_dyn(main, c, name, entry) do
    put_dyns(main, c, [{name, entry}])
    {:sym, name}
  end

  @doc """
  put_dyn/4 for all of `methods`, [{name, entry}], the later of two of a name. The class's table is written
  once: each write copies it, and makes the VM scan every process (Rails gives a model 21 methods a column).
  """
  def put_dyns(_, _, []), do: nil

  def put_dyns(main, c, methods) do
    for {name, entry} <- methods do
      core_change(main, c, "#{c}##{name} defined")
      check_override!(main, c, name)
      RuBEAM.Sealed.check!(c, name)
      RuBEAM.Native.SharedMap.share(entry)
    end

    dyn_lock(main, fn ->
      key = {:rubeam_dm, main, c}
      :persistent_term.put(key, Enum.into(methods, :persistent_term.get(key, %{})))
      names = :persistent_term.get({:rubeam_dyn_names, main}, %{})
      # (whether its first definition returns the changed object too: see Eval)
      new = for {name, entry} <- Enum.reverse(methods), not is_map_key(names, name), into: %{}, do: {name, match?({:fn, _, _, true}, entry)}
      if new != %{}, do: :persistent_term.put({:rubeam_dyn_names, main}, Map.merge(names, new))
      for {name, _} <- methods, do: put_dyn_visibility(main, c, name, nil)
    end)

    RuBEAM.Native.Record.methods_defined(main, Enum.map(methods, &elem(&1, 0)))
    RuBEAM.MethodCache.changed()
    nil
  end

  # The tables of what was defined at run time are read, changed and written
  # back, and all processes share them: one at a time, or two threads defining
  # methods at once each lose some of the other's.
  defp dyn_lock(main, fun), do: RuBEAM.Native.Lock.with_lock({:rubeam_dyn, main}, fun)

  @doc "is a method private by what the program did as it ran"
  def dyn_private?(main, c, name), do: dyn_visibility(main, c, name) in [:private, :protected]

  @doc "the visibility the program gave a method as it ran (:private, :protected, :public), or nil"
  def dyn_visibility(main, c, name), do: Map.get(:persistent_term.get({:rubeam_dyn_private, main}, %{}), {c, name})

  # (nil: as it's defined, public for one of put_dyn's)
  def put_dyn_visibility(main, c, name, vis) do
    if vis != dyn_visibility(main, c, name) do
      dyn_lock(main, fn ->
        t = :persistent_term.get({:rubeam_dyn_private, main}, %{})
        :persistent_term.put({:rubeam_dyn_private, main}, if(vis, do: Map.put(t, {c, name}, vis), else: Map.delete(t, {c, name})))
      end)

      # (what `public?` has kept)
      for {:rubeam_public, _, ^name} = k <- :erlang.get_keys(), do: :erlang.erase(k)
      RuBEAM.MethodCache.changed()
    end
  end

  @doc """
  A call whose compiled clauses (one per class of the program with a method of
  this name) didn't match: an object of another class has a method of this name
  only if one was defined at run time (every such definition passes put_dyn),
  else it's the builtin one, found without a method-cache lookup.
  """
  def static_rest(env, %Obj{mod: m} = r, name, args, kw, blk) when m != nil do
    if is_map_key(:persistent_term.get({:rubeam_dyn_names, env.program.main}, %{}), name),
      do: call(env, r, name, args, kw, blk),
      else: I.no_user_method(r, name, args, kw, blk, env)
  end

  def static_rest(env, r, name, args, kw, blk), do: call(env, r, name, args, kw, blk)

  @doc "`catch(:tag) { … }`, unless a method of the name was defined as the program ran"
  def catching(env, self, tag, blk) do
    if is_map_key(:persistent_term.get({:rubeam_dyn_names, env.program.main}, %{}), "catch"),
      do: call(env, self, :catch, "catch", [tag], nil, blk),
      else: RuBEAM.Builtins.catching(tag, blk, env)
  end

  @doc "`o.class` and `o.nil?` of an object whose class defines neither (Compiler.core_fallback)"
  def obj_class(env, %Obj{class: c} = r) do
    if is_map_key(:persistent_term.get({:rubeam_dyn_names, env.program.main}, %{}), "class"),
      do: call(env, r, :class, "class", [], nil, nil),
      else: {:class, Values.shown_class(c)}
  end

  def obj_nil?(env, %Obj{} = r) do
    if is_map_key(:persistent_term.get({:rubeam_dyn_names, env.program.main}, %{}), "nil?"),
      do: call(env, r, :nil?, "nil?", [], nil, nil),
      else: false
  end

  @doc "static_rest/6 given the name's atom; _plain: no core class has an extension of the name"
  def static_rest(env, %Obj{mod: m} = r, ma, name, args, kw, blk) when m != nil do
    if is_map_key(:persistent_term.get({:rubeam_dyn_names, env.program.main}, %{}), name),
      do: call(env, r, name, args, kw, blk),
      else: no_user_builtin(env, r, ma, name, args, kw, blk)
  end
  def static_rest(env, r, ma, name, args, kw, blk), do: call(env, r, ma, name, args, kw, blk)
  def static_rest_plain(env, %Obj{mod: m} = r, ma, name, args, kw, blk) when m != nil, do: static_rest(env, r, ma, name, args, kw, blk)
  def static_rest_plain(env, r, ma, name, args, kw, blk), do: call_plain(env, r, ma, name, args, kw, blk)

  # I.no_user_method of an object: its class's builtin, by the name's atom
  defp no_user_builtin(env, r, ma, name, args, kw, blk) when is_atom(ma) and ma != nil,
    do: builtin_kw(r, ma, name, args, kw, blk, env)

  defp no_user_builtin(env, r, _ma, name, args, kw, blk), do: I.no_user_method(r, name, args, kw, blk, env)

  @doc "undef_method / remove_method of a method defined at run time; false when it isn't one"
  def drop_dyn(main, c, name) do
    key = {:rubeam_dm, main, c}

    dyn_lock(main, fn ->
      case :persistent_term.get(key, %{}) do
        %{^name => _} = t -> (:persistent_term.put(key, Map.delete(t, name)); put_dyn_visibility(main, c, name, nil); RuBEAM.MethodCache.changed(); true)
        _ -> false
      end
    end)
  end

  # a class's singleton methods defined at boot: the table of "<c>.singleton"
  def singleton_key(c), do: c <> ".singleton"

  def dyn_table(main, c), do: :persistent_term.get({:rubeam_dm, main, c}, %{})

  # modules included at run time (`include Module.new`), latest first
  def dyn_includes(main, c), do: :persistent_term.get({:rubeam_dinc, main, c}, [])

  def dyn_include(main, c, m) do
    core_change(main, c, "#{inspect(m)} included into #{c}")
    key = {:rubeam_dinc, main, c}
    dyn_lock(main, fn -> :persistent_term.put(key, [m | List.delete(:persistent_term.get(key, []), m)]) end)
    RuBEAM.MethodCache.changed()
  end

  def dyn_method(program, c, name) do
    main = program.main

    case :persistent_term.get({:rubeam_dm, main, c}, nil) do
      %{^name => e} -> {:dynamic_in, c, e}
      _ ->
        # (and what boot defined on a module it includes: a concern's
        # `module_eval "def …"` from its own class methods)
        static = case program.classes[c] do
          %{includes: inc} -> inc
          _ -> []
        end

        Enum.find_value(dyn_includes(main, c) ++ static, &dyn_method(program, &1, name))
    end
  end

  # calling an entry: the plain value / the mutating form
  # (a singleton method's hidden method is Object's: found as a private one)
  def call_dyn(env, {:class, _} = recv, {:target, t, caps}, args, kw, blk) do
    case I.user_method(recv, t, env.program, true) do
      {:compiled, mod, fun, _} -> apply(mod, fun, [recv, caps ++ args, kw, blk])
      _ -> I.call(recv, t, caps ++ args, kw, blk, env)
    end
  end

  def call_dyn(env, recv, {:target, t, caps}, args, kw, blk), do: I.call(recv, t, caps ++ args, kw, blk, env)
  def call_dyn(_env, recv, {:fn, mod, fun, true}, args, kw, blk), do: elem(apply(mod, fun, [recv, args, kw, blk]), 0)
  def call_dyn(_env, recv, {:fn, mod, fun, false}, args, kw, blk), do: apply(mod, fun, [recv, args, kw, blk])

  def call_dyn(env, recv, {:block, b}, args, kw, _blk), do: elem(run_as_method(env, recv, b, wk(args, kw)), 0)

  @doc """
  A block run with self = recv (`instance_exec`, a method made by `define_method`): {value,
  self after it}. One written to run with another self has a form for that
  (Compiler.self_block_fun). Any other was compiled for the object whose method it's in: it
  can take recv in its place unless it calls that class's own methods and recv is of another
  class, or it changes a self that's a value. Then it raises: it ran with its own self, and
  `run { @x }` read the wrong object's.
  """
  def on_self(_env, recv, %RuBEAM.Proc{body: {:self_compiled, _, sf}}, args), do: sf.(recv, args)

  def on_self(env, recv, b, args) do
    f = case(b, do: (f when is_function(f, 1) -> f; %RuBEAM.Proc{body: {:compiled, f}} -> f; _ -> nil))

    case f && RuBEAM.Builtins.block_params(f) do
      %{self: use} ->
        obj? = is_struct(recv, RuBEAM.Obj)
        kind? = obj? and use.class != nil and Values.is_a?(recv, use.class, env.program)
        holder? = match?(%{ivars: %{__holder__: _}}, recv)

        cond do
          # (a plain object that's changed: only in the variable that has it, not in recv)
          (not use.writes or holder? or use.boxed) and f.(:__rubeam_self__) === recv -> {I.call_block(b, args, env), recv}
          (kind? or use.calls == []) and (obj? or not use.ivars) and (not use.writes or (holder? and not use.boxed)) -> {f.({:rubeam_self, recv, args}), recv}
          true -> other_self(recv, use)
        end

      _ ->
        {I.call_block(b, args, env), recv}
    end
  end

  defp other_self(recv, use) do
    what =
      cond do
        use.sets -> "sets an instance variable"
        use.writes -> "calls a method that may change its object (by send, or one whose name does elsewhere)"
        use.calls != [] -> "calls #{use.class}'s #{Enum.join(use.calls, ", ")}"
        true -> "reads instance variables"
      end

    RuBEAM.RubyError.raise!("NotImplementedError", "a block written in a method of #{use.class}, that #{what}, was run with #{Values.shown_class(Values.class_of(recv))}'s self by instance_exec or as a method: RuBEAM compiled it for its own. Give the block the object as a parameter (`{ |o| o.name }`), or `include RuBEAM::Holder` in a class whose objects it changes")
  end

  @doc "A method changed the object it was called on, whose variable the block given to it changed as well: one of the two would be lost"
  def one_changed!(was, now, _) when was === now, do: :ok
  def one_changed!(was, {t, _} = now, name) when t == :vt, do: one_changed!(was, unvec(now), name)
  def one_changed!(was, {:pv, _, _, _} = now, name), do: one_changed!(was, unvec(now), name)

  def one_changed!(was, _, name) do
    RuBEAM.RubyError.raise!("NotImplementedError", "#{Values.shown_class(Values.class_of(was))}##{name} changes its object, and so did the block it was given: one of the changes would be lost. " <>
      "Loop over a copy (`o = obj.dup; o.#{name} { … obj … }`), or `include RuBEAM::Holder` in the class")
  end

  defp run_as_method(env, recv, b, args), do: on_self(env, recv, b, args)

  def mutating_dyn(env, recv, {:block, b}, args, kw, _blk) do
    {v, new} = run_as_method(env, recv, b, wk(args, kw))
    {v, new, if(new === recv, do: :called, else: :mutated)}
  end

  def mutating_dyn(env, {:class, _} = recv, {:target, _, _} = e, args, kw, blk),
    do: {call_dyn(env, recv, e, args, kw, blk), recv, :called}

  def mutating_dyn(env, recv, {:target, t, caps}, args, kw, blk), do: mutating(env, recv, t, caps ++ args, kw, blk)

  def mutating_dyn(_env, recv, {:fn, mod, fun, true}, args, kw, blk) do
    {v, new, _} = apply(mod, fun, [recv, args, kw, blk])
    {v, new, if(new === recv, do: :called, else: :mutated)}
  end

  def mutating_dyn(_env, recv, {:fn, mod, fun, false}, args, kw, blk), do: {apply(mod, fun, [recv, args, kw, blk]), recv, :called}

  @doc """
  `dup` / `clone`: the copy (objects are values: the same one, or a holder's with
  its own state) after the class's initialize_dup or initialize_clone, or its
  initialize_copy, ran on it.
  """
  def copied(%{program: %{main: _}} = env, copy, orig, hook) do
    case run_hook(env, copy, hook, [orig]) do
      nil -> run_hook(env, copy, "initialize_copy", [orig]) || copy
      new -> new
    end
  end

  def copied(_env, copy, _orig, _hook), do: copy

  @doc "obj with M's methods: of the hidden class made for the two while compiling (Compiler.Extends)"
  def extended(env, %Obj{class: c} = o, {:class, m}) do
    hook = RuBEAM.Compiler.Extends.hook_name(m)
    name = RuBEAM.Compiler.Extends.extended_name(c, m)

    cond do
      # (M's methods are there already, but Ruby calls M.extended each time)
      RuBEAM.Values.is_a?(o, m, env.program) ->
        cond do
          I.user_method(o, hook, env.program, true) -> run_hook(env, o, hook, [])
          I.user_method({:class, m}, "extended", env.program, true) -> cant_extend(o, m, "its class includes it, and #{m}.extended can't be run on it")
          true -> o
        end

      is_map_key(o.ivars, :__holder__) ->
        cant_extend(o, m, "its state is shared by its copies, which wouldn't be extended")

      k = env.program.classes[name] ->
        o = %{o | class: name, mod: k.mod}
        run_hook(env, o, hook, []) || o

      true ->
        cant_extend(o, m, "the compiler didn't see that a #{RuBEAM.Values.shown_class(c)} may get there. Extend it where it's made (`x = #{RuBEAM.Values.shown_class(c)}.new; x.extend(#{m})`), or include #{m} in a subclass")
    end
  end

  def extended(_env, o, m), do: cant_extend(o, RuBEAM.Values.describe(m), "not a module known while compiling")

  defp cant_extend(o, m, why),
    do: RuBEAM.RubyError.raise!("NotImplementedError", "can't extend this #{RuBEAM.Values.shown_class(o.class)} with #{m}: #{why}")

  def copy_super(_env, self, "initialize_copy", _args), do: self
  def copy_super(env, self, _hook, args), do: run_hook(env, self, "initialize_copy", Enum.take(args, 1)) || self

  # (private ones too; compiled ones use the mutating convention, see Mutation)
  defp run_hook(env, %Obj{mod: m} = o, name, args) do
    case I.user_method(o, name, env.program, true) do
      nil -> nil
      {:dynamic, e} -> env |> mutating_dyn(o, e, args, nil, nil) |> elem(1)
      _ -> m |> apply(String.to_atom("rb_" <> name), [o, args, nil, nil]) |> elem(1)
    end
  end

  # (Hash#[] of a plain Hash subclass: a miss asks the class's own `default`)
  def obj_builtin(env, %Obj{ivars: %{__value__: {:hash, p}}} = r, "[]", [k], nil, _blk) do
    case Values.h_find(p, k) do
      {_, v} -> v
      nil -> hash_default(env, r, k)
    end
  end

  def obj_builtin(env, %Obj{ivars: %{__value__: {:dhash, p, _}}} = r, "[]", [k], nil, _blk) do
    case Values.held_find(p, k) do
      {_, v} -> v
      nil -> hash_default(env, r, k)
    end
  end

  def obj_builtin(env, %Obj{ivars: %{__value__: {:mhash, _, _} = h}} = r, "[]", [k], nil, _blk) do
    case Values.mh_get(h, k) do
      {:ok, v} -> v
      _ -> hash_default(env, r, k)
    end
  end

  def obj_builtin(_env, %Obj{ivars: %{__value__: {:dhash, p, _}}}, name, [k], nil, _blk) when name in ["key?", "has_key?", "include?", "member?"],
    do: Values.held_find(p, k) != nil

  def obj_builtin(_env, %Obj{ivars: %{__value__: {:hash, p}}}, name, [k], nil, _blk) when name in ["key?", "has_key?", "include?", "member?"],
    do: Values.h_key?(p, k)

  def obj_builtin(env, r, name, args, kw, blk), do: builtin_kw(r, name, args, kw, blk, env)

  @doc """
  `super` (or an inherited method) into the builtin class of a value subclass
  (`class Headers < Hash; def []=(k, v) = super(k.downcase, v)`): returns
  `{value, self}`, self updated when the builtin method mutates the value.
  """
  # A sealed read of a plain Hash (no default) from a subclass's method
  # (`OrderedOptions#[]`: `super(key.to_sym)`), answered here: through
  # Builtins.mutate and obj_builtin it was 26 runtime calls, 460 ns (CRuby 50).
  # A miss of `[]` asks the class's own `default`, as Hash#[] does.
  def value_super(env, %Obj{ivars: %{__value__: {:hash, p}}} = s, name, args, nil, blk)
      when name in ["[]", "fetch", "key?", "has_key?", "include?", "member?"] and (blk == nil or name != "fetch") do
    case {name, args} do
      {"[]", [k]} ->
        case Values.h_find(p, k) do
          {_, v} -> {v, s}
          nil -> {hash_default(env, s, k), s}
        end

      {"fetch", [k]} ->
        case Values.h_find(p, k) do
          {_, v} -> {v, s}
          nil -> {obj_builtin(env, s, name, args, nil, blk), s}
        end

      {"fetch", [k, d]} ->
        case Values.h_find(p, k) do
          {_, v} -> {v, s}
          nil -> {d, s}
        end

      {_, [k]} when name != "[]" and name != "fetch" ->
        {Values.h_key?(p, k), s}

      _ ->
        value_super_general(env, s, name, args, nil, blk)
    end
  end

  # (a large one)
  def value_super(env, %Obj{ivars: %{__value__: {:mhash, _, _} = h}} = s, name, [k], nil, blk)
      when name in ["[]", "key?", "has_key?", "include?", "member?"] or (name == "fetch" and blk == nil) do
    case Values.mh_get(h, k) do
      {:ok, v} -> {if(name in ["[]", "fetch"], do: v, else: true), s}
      _ when name == "[]" -> {hash_default(env, s, k), s}
      _ when name == "fetch" -> {obj_builtin(env, s, name, [k], nil, blk), s}
      _ -> {false, s}
    end
  end

  # (a Hash with a default, InheritableOptions': a key it has needs no default)
  def value_super(env, %Obj{ivars: %{__value__: {:dhash, p, _}}} = s, "[]", [k], nil, blk) do
    case Values.held_find(p, k) do
      {_, v} -> {v, s}
      nil -> value_super_general(env, s, "[]", [k], nil, blk)
    end
  end

  # (`params.empty?`: Rails asks several a request, 450 -> 150 ns)
  def value_super(env, %Obj{ivars: %{__value__: v}} = s, name, [], nil, blk) when name in ["empty?", "size", "length"] do
    case value_size(v) do
      nil -> value_super_general(env, s, name, [], nil, blk)
      n -> {if(name == "empty?", do: n == 0, else: n), s}
    end
  end

  def value_super(env, %Obj{ivars: %{__value__: _}} = s, name, args, kw, blk), do: value_super_general(env, s, name, args, kw, blk)

  # Object's and Exception's own that change the object, where another class has one of the name
  def value_super(env, %Obj{} = s, name, args, nil, blk) when name in @object_changers do
    case RuBEAM.Builtins.mutate(s, String.to_existing_atom(name), name, args, blk, env) do
      :none -> {obj_builtin(env, s, name, args, nil, blk), s}
      changed -> changed
    end
  end

  # (an object's own `public_send` that ends in Ruby's, whose method may change it)
  def value_super(env, %Obj{mod: m} = s, name, [meth | rest], kw, blk) when m != nil and name in ["send", "public_send", "__send__"] do
    meth = method_name(meth, env)

    if name != "public_send" or public?(env, s, meth),
      do: (({v, new, _} = sent(env, s, meth, rest, kw, blk)); {v, new}),
      else: {hidden_call(env, nil, s, meth, rest, kw, blk), s}
  end

  def value_super(env, s, name, args, kw, blk), do: {obj_builtin(env, s, name, args, kw, blk), s}

  defp value_size({:hash, p}) when is_list(p), do: length(p)
  defp value_size({:dhash, p, _}), do: Values.held_size(p)
  defp value_size({:mhash, m, _}), do: map_size(m)
  defp value_size(_), do: nil

  @doc """
  `super` from a compiled method of `owner` with no compiled method above it:
  a method defined at run time after `owner` in the receiver's ancestors (a
  module included at run time, as Rails' generated attribute methods are),
  else the builtin one.
  """
  def super_dyn(env, s, owner, name, args, kw, blk) do
    case dyn_after(env, s, owner, name) do
      nil -> obj_builtin(env, s, name, args, kw, blk)
      e -> call_dyn(env, s, e, args, kw, blk)
    end
  end

  @doc "`super` from a class method that no superclass has: Class', Module's or Object's own by that name, else the builtin one"
  def class_super(env, {:class, c} = s, name, args, kw, blk) do
    case I.class_object_method(c, name, env.program, false) do
      nil -> Builtins.call(s, name, I.with_kw(args, kw), blk, env)
      m -> I.invoke_value(m, s, args, kw, blk, env)
    end
  end

  def class_super(env, s, name, args, kw, blk), do: Builtins.call(s, name, I.with_kw(args, kw), blk, env)

  @doc "class_super by a name whose methods may change their arguments: {value, those it changed, or nil}"
  def class_super_mut(env, {:class, c} = s, name, args, kw, blk) do
    with {:compiled, mod, _, _} <- I.class_object_method(c, name, env.program, true),
         rb = String.to_atom("rb_" <> name),
         true <- exported?(mod, String.to_atom("rb_" <> name <> "__plain")) do
      {v, _, outs} = apply(mod, rb, [s, args, kw, blk])
      {v, outs}
    else
      _ -> {class_super(env, s, name, args, kw, blk), nil}
    end
  end

  @doc "super_dyn from a method that may change self: {value, self}"
  def super_dyn_mut(env, s, owner, name, args, kw, blk) do
    case dyn_after(env, s, owner, name) do
      nil when name in @object_changers or name in ["send", "public_send"] -> value_super(env, s, name, args, kw, blk)

      nil ->
        {obj_builtin(env, s, name, args, kw, blk), s}

      e ->
        {v, new, _} = mutating_dyn(env, s, e, args, kw, blk)
        {v, new}
    end
  end

  defp dyn_after(%{program: %{main: main} = program}, s, owner, name) do
    if is_map_key(:persistent_term.get({:rubeam_dyn_names, main}, %{}), name) do
      chain = full_ancestors(main, program, Values.class_of(s))

      case Enum.drop_while(chain, &(&1 != owner)) do
        [_ | after_owner] ->
          Enum.find_value(after_owner, fn c ->
            case dyn_table(main, c) do
              %{^name => e} -> e
              _ -> nil
            end
          end)

        [] ->
          nil
      end
    end
  end

  defp dyn_after(_env, _s, _owner, _name), do: nil

  # a class's ancestors with the modules included at run time: after the ones
  # its source includes (Rails includes its generated modules first, from
  # `inherited`, so they come last of the class's modules)
  defp full_ancestors(_main, _program, nil), do: []

  defp full_ancestors(main, program, c) do
    case program.classes do
      %{^c => %RuBEAM.Klass{superclass: sup, includes: inc}} -> [c | inc] ++ dyn_includes(main, c) ++ full_ancestors(main, program, sup)
      _ -> [c | dyn_includes(main, c)]
    end
  end

  @doc false
  # a Hash subclass that defines `default` answers a missing key with it, others
  # with the hash's own
  # (what the lookup found is called: I.call would look it up again)
  def hash_default(env, %Obj{ivars: %{__value__: h}} = s, k) do
    case I.user_method(s, "default", env.program, true) do
      nil -> if elem(h, 0) == :dhash, do: Builtins.call(h, :"[]", "[]", [k], nil, env)
      m -> I.invoke_value(m, s, [k], nil, nil, env)
    end
  end

  # (the name's atom found once, for both tries)
  defp value_super_general(env, s, name, args, kw, blk) do
    ma = Builtins.ma(name)

    case Builtins.mutate(s, ma, name, wk(args, kw), blk, env) do
      :none when name == "[]" -> {obj_builtin(env, s, name, args, kw, blk), s}
      :none -> {Builtins.call(s, ma, name, wk(args, kw), blk, env), s}
      {ret, new} -> {ret, new}
    end
  end

  def value_obj(obj, base), do: %{obj | ivars: Map.put(obj.ivars, :__value__, RuBEAM.Values.empty_value(base))}

  @doc """
  A class module's `$handle_undefined_function`: `rb_<name>` (or `rb_<name>__plain`)
  for a method of Object's own is called there; one nobody defines is the builtin Object
  method, as the compiler's stubs would have done (a mutating method's form
  returns `{value, self, inout args}`).
  """
  def missing_method(env, mod, fun, [s, a, k, b] = args, mut) do
    # what it found, kept for every process until a method is defined at run
    # time: a request's process would otherwise look up each one again (39
    # on /posts, 0.7 µs each). A key is written once (persistent_term copies
    # its index then), never rewritten (that would make the VM scan every
    # process): once methods are defined after it, each process keeps its own.
    v = RuBEAM.MethodCache.version()
    key = {:rubeam_missing, mod, fun, is_struct(s, Obj)}

    how =
      case :persistent_term.get(key, nil) do
        {^v, how} ->
          how

        nil ->
          how = missing_how(env, mod, fun, s, mut)
          RuBEAM.Once.put(key, {v, how})
          how

        _stale ->
          case PD.get(key) do
            {^v, how} -> how
            _ -> (how = missing_how(env, mod, fun, s, mut); PD.put(key, {v, how}); how)
          end
      end

    run_missing(how, env, mod, fun, args, s, a, k, b)
  end

  def missing_method(_env, mod, fun, args, _mut) do
    if :erlang.function_exported(mod, fun, length(args)),
      do: apply(mod, fun, args),
      else: :erlang.raise(:error, :undef, [{mod, fun, args, []}])
  end

  defp missing_how(env, mod, fun, s, mut) do
    # (the module has it: the VM asked a slim class for the function, and this of the
    # whole one, which took its place in between: RuBEAM.Cold)
    if :erlang.function_exported(mod, fun, 4), do: {:apply, mod, fun}, else: missing_how(env, mod, fun, Atom.to_string(fun), s, mut)
  end

  defp missing_how(env, mod, _fun, name, s, mut) do
    case name do
      "rb_" <> rest ->
        {name, plain?} =
          if String.ends_with?(rest, "__plain"),
            do: {binary_part(rest, 0, byte_size(rest) - 7), true},
            else: {rest, false}

        inout = not plain? and Map.get(mut, name)

        case is_struct(s, Obj) and I.user_method(s, name, env.program, true) do
          # Object's, inherited: the class has no stub for it (Compiler.forwarded?)
          {:compiled, owner, f, _} when owner != mod ->
            {:apply, owner, if(is_list(inout), do: String.to_atom("rb_" <> name), else: f)}

          # defined while the program booted (define_method, module_eval)
          {:dynamic, e} -> {:dynamic, e, inout}
          # an attr_writer whose name another class's mutating method shares
          {:writer, iv} -> {:writer, iv, inout}
          {:reader, iv} -> {:reader, iv, inout}
          # (a method its value or every object has isn't for method_missing: known once
          # for the class and the name, not looked into on each call)
          _ when is_list(inout) -> {if(RuBEAM.MethodTables.object?(name) or value_method?(s, name) or (RuBEAM.MethodTables.exception?(name) and Values.is_a?(s, "Exception", env.program)), do: :value_own, else: :value_super), name, inout}
          _ -> {:builtin, name}
        end

      _ ->
        :undef
    end
  end

  defp run_missing({:apply, owner, f}, _env, _mod, _fun, _args, s, a, k, b), do: apply(owner, f, [s, a, k, b])

  defp run_missing({:dynamic, e, inout}, env, _mod, _fun, _args, s, a, k, b) do
    {v, new, _} = mutating_dyn(env, s, e, a, k, b)
    if is_list(inout), do: {v, new, outs(inout, a)}, else: v
  end

  defp run_missing({:writer, iv, inout}, _env, _mod, _fun, _args, s, a, _k, _b) do
    v = hd(a)
    new = RuBEAM.Holder.put(s, iv, v)
    if is_list(inout), do: {v, new, outs(inout, a)}, else: v
  end

  defp run_missing({:reader, iv, inout}, _env, _mod, _fun, _args, s, a, _k, _b) do
    v = RuBEAM.Holder.get(s.ivars, iv)
    if is_list(inout), do: {v, s, outs(inout, a)}, else: v
  end

  defp run_missing({:value_own, name, inout}, env, _mod, _fun, _args, s, a, k, b) do
    {v, s} = value_super(env, s, name, a, k, b)
    {v, s, outs(inout, a)}
  end

  defp run_missing({:value_super, name, inout}, env, _mod, _fun, _args, s, a, k, b) do
    {v, s} = via_missing(env, s, name, a, k, b) || value_super(env, s, name, a, k, b)
    {v, s, outs(inout, a)}
  end

  defp run_missing({:builtin, name}, env, _mod, _fun, _args, s, a, k, b), do: obj_builtin(env, s, name, a, k, b)
  defp run_missing(:undef, _env, mod, fun, args, _s, _a, _k, _b), do: :erlang.raise(:error, :undef, [{mod, fun, args, []}])

  @doc "`` `cmd` ``: what the command printed; its status is `$?`"
  def backtick(cmd), do: RuBEAM.Command.capture(cmd)

  @doc "ARGV: the program's arguments, as the last change to it left them"
  def argv, do: :persistent_term.get(:rubeam_program_args, [])
  def argv_write(args), do: :persistent_term.put(:rubeam_program_args, args)

  @doc """
  A call by name (`send`, a Method object): a method at the top of a file too,
  which is a private one of every object
  """
  def send_call(env, recv, name, args, kw, blk) do
    case top_method(env, recv, name) do
      nil ->
        case class_private(env, recv, name) do
          nil -> if(kernel_function?(env, recv, name), do: kernel(env, name, args, kw, blk), else: I.call(recv, name, args, kw, blk, env))
          m -> I.invoke_value(m, recv, args, kw, blk, env)
        end

      m ->
        I.invoke_value(m, recv, args, kw, blk, env)
    end
  end

  defp class_private(env, {:class, c} = r, name) do
    with nil <- I.user_method(r, name, env.program, false),
         {_, m} <- I.private_object_method(c, name, env.program),
         do: m,
         else: (_ -> nil)
  end

  defp class_private(_, _, _), do: nil

  # Kernel's functions, which are private methods of every object too
  # (`xs.each(&method(:puts))`, `strings.map(&method(:Integer))`)
  # (a function's clauses, as every send asks: a map this size hashes the name)
  for n <- ~w(puts p pp print printf warn raise fail format sprintf Integer Float String Array Hash Rational
              rand srand sleep loop lambda proc catch throw exit abort at_exit gets system spawn open),
      do: defp(kernel_name?(unquote(n)), do: true)

  defp kernel_name?(_), do: false

  defp kernel_function?(env, recv, name),
    do:
      kernel_name?(name) and not match?({:io, _}, recv) and not match?({:class, _}, recv) and
        I.user_method(recv, name, env.program, true) == nil and object?(env, recv)

  # (not a BasicObject's: it goes to its method_missing)
  defp object?(env, %Obj{} = o), do: Values.is_a?(o, "Object", env.program)
  defp object?(_env, _value), do: true

  @doc "send_call's answer with the receiver after it, `{value, receiver, kind}`, or nil when it isn't such a method"
  def top_mutating(env, recv, name, args, kw, blk) do
    case top_method(env, recv, name) do
      nil -> if(kernel_function?(env, recv, name), do: {kernel(env, name, args, kw, blk), recv, :called})
      {:compiled, main, _, _} -> send_apply(main, String.to_atom("rb_" <> name), is_map_key(main.__mut__(), name), recv, args, kw, blk)
      m -> {I.invoke_value(m, recv, args, kw, blk, env), recv, :called}
    end
  end

  defp top_method(%{program: %{top: ms}} = env, recv, name) when is_map_key(ms, name), do: top_method(env, recv, name, ms)
  defp top_method(%{program: %{top: _}}, _recv, _name), do: nil

  # (the interpreter's program: Object's methods, with those at the top of a file)
  defp top_method(%{program: %{classes: %{"Object" => %{methods: ms}}}} = env, recv, name) when is_map_key(ms, name) do
    if match?(%RuBEAM.Method{private: true}, Map.fetch!(ms, name)), do: top_method(env, recv, name, ms)
  end

  defp top_method(_env, _recv, _name), do: nil

  # the receiver's own come first
  defp top_method(%{program: program} = env, recv, name, ms) do
    if I.user_method(recv, name, program, false) == nil and object?(env, recv) and
         (is_struct(recv, Obj) or I.call(recv, "respond_to?", [{:sym, name}], nil, nil, env) != true),
       do: Map.fetch!(ms, name)
  end

  @doc "a call that changes a variable's frozen literal (RuBEAM.Frozen); nil when it was never assigned"
  def frozen_error(_env, nil, m), do: RubyError.raise!("NoMethodError", "undefined method '#{m}' for nil")
  def frozen_error(env, x, _m), do: RubyError.raise!("FrozenError", "can't modify frozen #{RuBEAM.Values.class_of(x)}: #{I.inspect_value(x, env)}")

  def kernel(env, name, args, kw, blk) do
    case Builtins.kernel(name, args, kw, blk, env) do
      {:ok, v} -> v
      :none -> RubyError.raise!("NoMethodError", RuBEAM.Values.no_method(%Obj{class: "Object", ivars: %{}}, name))
    end
  end

  def new(env, {:class, c}, args, kw, blk), do: I.construct(c, args, kw, blk, env)

  def yield_block(_env, blk, args) when is_function(blk, 1), do: blk.(args)
  def yield_block(env, blk, args), do: I.call_block(blk, args, env)

  # Mutator sugar: returns {return_value, new_receiver, :mutated | :called}
  # Builtin values can't have user methods (classes are closed): skip the lookup.
  def mutating(env, recv, name, args, kw, blk)
      when not is_struct(recv, Obj) and not (is_tuple(recv) and tuple_size(recv) == 2 and elem(recv, 0) == :class) do
    case ext(env, recv, name) do
      nil ->
        builtin_mutating(env, recv, name, args, kw, blk)

      {mod, plain, mut} ->
        case ext_mcall(env, mod, plain, mut, recv, name, args, kw, blk, []) do
          {v, new, _} when new !== recv -> {v, new, :mutated}
          {v, _, _} -> {v, recv, :called}
        end
    end
  end

  # `klass.allocate.send(:initialize, …)`: compiled, it returns the object
  def mutating(env, %Obj{mod: m} = recv, "initialize", args, kw, blk) when m != nil do
    new =
      case I.user_method(recv, "initialize", env.program, true) do
        {:compiled, owner, _, _} -> owner.rb_initialize(recv, args, kw, blk)
        _ -> recv
      end

    {nil, new, if(new === recv, do: :same, else: :mutated)}
  end

  # `obj.public_send(m, …)` on an object whose class has no `send` of its own:
  # the named method, without first looking `send` up as a method of the
  # program's, then as method_missing, then as a builtin (430 ns a call)
  def mutating(env, recv, "public_send", [meth | rest] = args, kw, blk) when is_binary(meth) or (tuple_size(meth) == 2 and elem(meth, 0) == :sym) do
    name = if is_binary(meth), do: meth, else: elem(meth, 1)

    if public?(env, recv, name),
      do: mutating(env, recv, "__send__", args, kw, blk),
      else: {hidden_call(env, nil, recv, name, rest, kw, blk), recv, :same}
  end

  @sends %{"send" => :rb_send, "public_send" => :rb_public_send, "__send__" => :rb___send__}
  def mutating(env, %Obj{mod: m} = recv, s, [meth | rest], kw, blk)
      when m != nil and is_map_key(@sends, s) and (is_binary(meth) or (tuple_size(meth) == 2 and elem(meth, 0) == :sym)) do
    if exported?(m, Map.fetch!(@sends, s)) do
      mutating_named(env, recv, s, [meth | rest], kw, blk)
    else
      sent(env, recv, if(is_binary(meth), do: meth, else: elem(meth, 1)), rest, kw, blk)
    end
  end

  def mutating(env, %Obj{mod: m} = recv, name, args, kw, blk) when m != nil, do: mutating_named(env, recv, name, args, kw, blk)

  def mutating(env, recv, name, args, kw, blk) do
    case core_dyn_call(env, recv, name, args) do
      nil -> core_mutating(env, recv, name, args, kw, blk)
      {e, args} -> mutating_dyn(env, recv, e, args, kw, blk)
    end
  end

  # what Ruby's own `send` does, whatever the class has of that name
  defp sent(env, %Obj{mod: m} = recv, name, args, kw, blk) do
    # (initialize returns the object: its own clause of mutating)
    if name == "initialize",
      do: mutating(env, recv, name, args, kw, blk),
      else: top_mutating(env, recv, name, args, kw, blk) || send_named(env, recv, m, name, args, kw, blk)
  end

  # (kept like send_named's answer, for the methods compiled with the program)
  defp public?(env, %Obj{mod: m} = recv, name) when m != nil do
    case :erlang.get({:rubeam_public, m, name}) do
      true ->
        true

      _ ->
        pub? = I.visibility(recv, name, env.program) == :public
        if pub? and match?({:compiled, _, _, _}, I.user_method(recv, name, env.program, true)), do: :erlang.put({:rubeam_public, m, name}, true)
        pub?
    end
  end

  defp public?(env, recv, name), do: I.visibility(recv, name, env.program) == :public

  @doc "Would hidden_call turn this call away? Asked where the classes with a private `name` aren't all listed (Compiler.unlisted_clauses)"
  def hidden?(env, me, recv, name) when is_struct(recv, Obj) or (is_tuple(recv) and elem(recv, 0) == :class) do
    vis = I.visibility(recv, name, env.program)
    vis != :public and not (vis == :protected and kin?(env, me, recv, name))
  end

  def hidden?(_env, _me, _recv, _name), do: false

  @doc """
  A call from outside of a method that's private or protected in the receiver's
  class (`me`: the caller's self): what method_missing answers, or a NoMethodError
  """
  def hidden_call(env, me, recv, name, args, kw, blk) do
    vis = I.visibility(recv, name, env.program)

    cond do
      vis == :public or (vis == :protected and kin?(env, me, recv, name)) ->
        call(env, recv, name, args, kw, blk)

      I.user_method(recv, "method_missing", env.program, true) != nil ->
        call(env, recv, "method_missing", [{:sym, name} | args], kw, blk)

      true ->
        RuBEAM.RubyError.raise!("NoMethodError", "#{vis} method '#{name}' #{if vis != :undefined, do: "called "}for #{Values.describe(recv)}")
    end
  end

  # the line a compiled method is defined at (Compiler.program): a class
  # module's table, decompressed once a process here, as a protected call may
  # come in a loop
  defp def_line(env, mod, kind, name) do
    lines =
      case :erlang.get({:rubeam_def_lines, mod}) do
        :undefined ->
          l = def_lines(env.program, mod)
          :erlang.put({:rubeam_def_lines, mod}, l)
          l

        l ->
          l
      end

    lines[{kind, name}]
  end

  @doc "A class module's method lines, `%{{:i | :s, name} => line}` (Compiler.program)"
  def def_lines(program, mod), do: Values.unz((program[:def_lines] || %{})[mod] || %{})

  # may `me` call the receiver's protected method: is it of the class that defines it
  defp kin?(_env, nil, _recv, _name), do: false

  defp kin?(env, {:class, a}, {:class, b}, name) do
    at = fn k -> if(is_map_key(k.smethods, name), do: def_line(env, k.mod, :s, name) || k.name) end
    wanted = I.find_in_chain(b, env.program, at)
    wanted != nil and I.find_in_chain(a, env.program, &(at.(&1) == wanted)) == true
  end

  defp kin?(env, me, recv, name) do
    main = env.program[:main]
    dyn? = fn k -> main != nil and is_map_key(dyn_table(main, k.name), name) end
    has = fn k -> if(is_map_key(k.methods, name) or List.keymember?(k.attrs, name, 0) or dyn?.(k), do: {k.mod, name}) end
    at = fn k -> (h = has.(k)) && (def_line(env, elem(h, 0), :i, name) || h) end
    wanted = I.find_in_chain(Values.class_of(recv), env.program, at)
    wanted != nil and I.find_in_chain(Values.class_of(me), env.program, &(at.(&1) == wanted)) == true
  end

  # a compiled method found once per process for a class and name: it can't be
  # replaced at run time (check_override! raises), so the answer stays good
  defp send_named(env, recv, m, name, args, kw, blk) do
    case :erlang.get({:rubeam_send, m, name}) do
      {mod, fun, mut?} ->
        send_apply(mod, fun, mut?, recv, args, kw, blk)

      :undefined ->
        # (the class's own function of that name, as static_mutating calls it:
        # its __mut__ says which return convention it has)
        fun = with {:compiled, _, _, _} <- I.user_method(recv, name, env.program, false),
                   f = String.to_atom("rb_" <> name),
                   true <- exported?(m, f),
                   do: f,
                   else: (_ -> nil)

        if fun do
          mut? = is_map_key(m.__mut__(), name)
          :erlang.put({:rubeam_send, m, name}, {m, fun, mut?})
          send_apply(m, fun, mut?, recv, args, kw, blk)
        else
          mutating_named(env, recv, name, args, kw, blk)
        end
    end
  end

  defp send_apply(mod, fun, true, recv, args, kw, blk) do
    {v, new, _} = apply(mod, fun, [recv, args, kw, blk])
    {v, new, if(new === recv, do: :same, else: :mutated)}
  end

  defp send_apply(mod, fun, false, recv, args, kw, blk), do: {apply(mod, fun, [recv, args, kw, blk]), recv, :called}

  # a compiled class's own mutating method (`Headers#[]=`): keep the new self
  defp mutating_named(env, %Obj{mod: m} = recv, name, args, kw, blk) do
    case I.user_method(recv, name, env.program, false) do
      {:dynamic, e} -> mutating_dyn(env, recv, e, args, kw, blk)
      {:writer, iv} -> (v = hd(args); {v, RuBEAM.Holder.put(recv, iv, v), :mutated})
      found -> static_mutating(env, m, found, recv, name, args, kw, blk)
    end
  end

  defp core_mutating(env, recv, name, args, kw, blk) do
    if I.user_method(recv, name, env.program, false) do
      {call(env, recv, name, args, kw, blk), recv, :called}
    else
      case Builtins.mutate(recv, name, wk(args, kw), blk, env) do
        :none -> {call(env, recv, name, args, kw, blk), recv, :called}
        {ret, new} -> {ret, new, if(new === recv, do: :same, else: :mutated)}
      end
    end
  end

  @doc "does the object's class have a writer for attr (anything but an object of a class without one)"
  def writer?(env, %Obj{} = o, attr), do: I.user_method(o, attr <> "=", env.program, true) != nil
  def writer?(_, {:class, _}, _), do: true
  # (`text.split.push(x)`, where some class has an accessor called split: see write_held)
  def writer?(_, _, attr), do: not RuBEAM.Mutation.fresh_name?(attr)

  @doc "the object with `new` where its reader `attr`, which has no public writer, reads it from"
  def back_through(env, outer, attr, new, m) do
    if is_struct(outer, Obj) or match?({:class, _}, outer) or not RuBEAM.Mutation.fresh_name?(attr),
      do: back_in(env, outer, attr, new, m),
      else: outer
  end

  defp back_in(env, outer, attr, new, m) do
    if I.call(outer, attr, [], nil, nil, env) === new,
      do: outer,
      else: env |> write_through(outer, attr, new, :mutated, m) |> elem(1)
  end

  def find_dyn(program, %Obj{} = s, name) do
    case I.user_method(s, name, program, true) do
      {:dynamic, _} = d -> d
      _ -> nil
    end
  end

  defp static_mutating(env, m, found, recv, name, args, kw, blk) do
    if found do
      case Map.get(m.__mut__(), name) do
        nil ->
          {call(env, recv, name, args, kw, blk), recv, :called}

        _ ->
          {v, new, _} = apply(m, String.to_atom("rb_" <> name), [recv, args, kw, blk])
          # (nothing to write back when it didn't change: the reader may have no writer)
          {v, new, if(new === recv, do: :same, else: :mutated)}
      end
    else
      case via_missing(env, recv, name, args, kw, blk) || Builtins.mutate(recv, name, wk(args, kw), blk, env) do
        :none -> {call(env, recv, name, args, kw, blk), recv, :called}
        {ret, new} -> {ret, new, if(new === recv, do: :same, else: :mutated)}
      end
    end
  end

  # a name the object doesn't have, for a method_missing that may change self
  # (`bag.color = "red"`): {value, new self}. (`bag.extend(M)` is Object's, under a name of its own: Compiler.Extends)
  defp via_missing(env, %Obj{mod: m} = r, name, args, kw, blk) when m != nil and name not in ["method_missing", "__extend"] do
    if is_map_key(m.__mut__(), "method_missing") and missing?(env, r, name) do
      {v, new, _} = apply(m, :rb_method_missing, [r, [{:sym, name} | args], kw, blk])
      {v, new}
    end
  end

  defp via_missing(_, _, _, _, _, _), do: nil

  # is it for the object's own method_missing (no builtin method has the name)?
  defp missing?(env, r, name) do
    I.user_method(r, "method_missing", env.program, true) != nil and
      not RuBEAM.MethodTables.object?(name) and not value_method?(r, name) and
      not (RuBEAM.MethodTables.responds?("Enumerable", name) and RuBEAM.Values.is_a?(r, "Enumerable", env.program))
  end

  # a Hash or Array subclass's instance (ActiveSupport::OrderedOptions) answers
  # its value's own methods; any other name reaches method_missing
  # (`config.action_dispatch.tld_length = 1`), whose change to self is kept
  defp value_method?(%Obj{ivars: %{__value__: v}}, name) do
    cls = case v do
      {:hash, _} -> "Hash"
      {:mhash, _, _} -> "Hash"
      # (a Hash with a default proc: InheritableOptions over a parent, every
      # controller's config, whose `config.x = v` went to method_missing as a
      # read and was lost)
      {:dhash, _, _} -> "Hash"
      l when is_list(l) -> "Array"
      s when is_binary(s) -> "String"
      _ -> nil
    end

    cls == nil or RuBEAM.MethodTables.responds?(cls, name) != false
  end

  defp value_method?(_, _), do: false

  defp builtin_mutating(env, recv, name, args, kw, blk) do
    ma = Builtins.ma(name)

    case Builtins.mutate(recv, ma, name, wk(args, kw), blk, env) do
      :none -> {call(env, recv, ma, name, args, kw, blk), recv, :called}
      {ret, new} -> {ret, new, if(new === recv, do: :same, else: :mutated)}
    end
  end

  # what a block with a `&blk` parameter is called with: {its block, its arguments}
  def block_arg({:__rubeam_block__, blk, args}), do: {blk, args}
  def block_arg(args), do: {nil, args}

  @doc "mutating/6 and send_inout/5 in a program where a class has a `send` of its own (or `public_send`, `__send__`: s)"
  def own_send(env, recv, s, args, kw, blk) do
    if own_send?(env, recv, s) do
      {v, new, kind, _} = called_by_name(env, recv, s, args, kw, blk)
      {v, new, kind}
    else
      mutating(env, recv, s, args, kw, blk)
    end
  end

  def own_send_inout(env, recv, s, args, kw, blk),
    do: if(own_send?(env, recv, s), do: called_by_name(env, recv, s, args, kw, blk), else: send_inout(env, recv, args, kw, blk))

  defp own_send?(env, recv, s), do: (is_struct(recv, Obj) or match?({:class, _}, recv)) and I.user_method(recv, s, env.program, true) != nil

  # (RT.mutating takes the name for Ruby's)
  defp called_by_name(env, recv, s, args, kw, blk) do
    case Map.get(apply(env.program.main, :__mut__, []), s) do
      nil ->
        {call(env, recv, s, args, kw, blk), recv, :same, Enum.drop(args, 1)}

      inout ->
        {v, new, outs} = mcall(env, recv, s, args, kw, blk, inout)
        args = Enum.zip(inout, outs) |> Enum.reduce(args, fn {i, o}, acc -> List.replace_at(acc, i, unvec(o)) end)
        {v, new, if(new !== recv, do: :mutated, else: :same), Enum.drop(args, 1)}
    end
  end

  # `obj.public_send(m, record, ...)`: the method may update its arguments as
  # well as obj (inout parameters, see RuBEAM.Mutation). Returns
  # {value, new_obj, kind, new_args}, the args without the method name.
  def send_inout(env, recv, [m | args], kw, blk) when is_binary(m) or (is_tuple(m) and elem(m, 0) == :sym) do
    name = if is_binary(m), do: m, else: elem(m, 1)
    inout = ((is_struct(recv, Obj) or match?({:class, _}, recv)) and Map.get(apply(env.program.main, :__mut__, []), name)) || []

    if inout != [] do
      {v, new, outs} = mcall(env, recv, name, args, kw, blk, inout)
      new_args = Enum.zip(inout, outs) |> Enum.reduce(args, fn {i, o}, acc -> List.replace_at(acc, i, unvec(o)) end)
      {v, new, if(new !== recv, do: :mutated, else: :same), new_args}
    else
      {v, new, kind} =
        case recv do
          %Obj{mod: m} when m != nil and name != "initialize" -> send_named(env, recv, m, name, args, kw, blk)
          _ -> mutating(env, recv, name, args, kw, blk)
        end

      {v, new, kind, args}
    end
  end

  def send_inout(env, recv, args, kw, blk) do
    {v, new, kind} = mutating(env, recv, "send", args, kw, blk)
    {v, new, kind, tl(args)}
  end

  # `coll[k].m(...)` changed the element: store it back (see write_through)
  def write_index(_env, coll, _k, _new, kind) when kind not in [:mutated, :maybe], do: {nil, coll, kind}

  def write_index(_env, coll, _k, %Obj{ivars: %{__holder__: _}}, _kind), do: {nil, coll, :same}

  def write_index(env, coll, k, new, :maybe) do
    {cur, _, _} = mutating(env, coll, "[]", [k], nil, nil)
    if cur === new, do: {nil, coll, :same}, else: write_index(env, coll, k, new, :mutated)
  end

  def write_index(env, coll, k, new, _kind) do
    {_, c2, _} = mutating(env, coll, "[]=", [k, new], nil, nil)
    {nil, c2, if(c2 === coll, do: :same, else: :mutated)}
  end

  # (no writer answered either: method_missing makes the value, a relation its
  # model's scope, `all.failed.to_sql`)
  defp through_missing(env, outer, writer, new, kind, m) do
    {_, o2, k} = mutating(env, outer, writer, [new], nil, nil)
    {nil, o2, k}
  rescue
    e in RuBEAM.RubyError ->
      if match?(%Obj{class: "NoMethodError"}, e.value) and String.contains?(to_string(RuBEAM.Values.exc_message(e.value)), "'#{writer}'"),
        do: if(kind == :maybe, do: {nil, outer, :same}, else: temp_mutation_error(m)),
        else: reraise(e, __STACKTRACE__)
  end

  # `x.r.m(...)` changed the value x.r returned: store it back into the
  # attribute / memoized ivar behind the reader. (Not through an `r=` writer:
  # a computed reader's writer may do something else entirely — Nokogiri's
  # `children=` re-attaches nodes.)
  # Returns {nil, new_x, kind} for rebinding x.
  # (:maybe — a user method mutating by its name: nothing to write back to is fine)
  def write_through(_env, outer, _r, _new, kind, _m) when kind not in [:mutated, :maybe], do: {nil, outer, kind}

  # a Holder changed in place: everyone who has it sees the change
  def write_through(_env, outer, _r, %Obj{ivars: %{__holder__: _}}, _kind, _m), do: {nil, outer, :same}

  def write_through(env, %Obj{} = outer, r, new, kind, m) do
    iv = String.to_atom("@" <> r)
    memo = :persistent_term.get({:rubeam_memo_readers, env.program.main}, %{})

    civ = memo_ivar(memo, outer, r, env)

    cond do
      match?({:writer, _}, civ) ->
        if kind == :maybe and I.call(outer, r, [], nil, nil, env) === new do
          {nil, outer, :same}
        else
          {_, o2, k} = mutating(env, outer, elem(civ, 1), [new], nil, nil)
          {nil, o2, k}
        end

      # not a reader of the ivar of that name
      civ == :computed ->
        if kind == :maybe, do: {nil, outer, :same}, else: temp_mutation_error(m)

      # unchanged (a method guessed mutating by its name)
      Map.get(RuBEAM.Holder.state(outer.ivars), if(civ in [nil, :either], do: iv, else: civ), :__rubeam_undef__) === new ->
        {nil, outer, :same}

      # `return @name.split(":").last if …; @name`: the ivar's value now, or another
      # that has nowhere to go (it was stored as the @name)
      civ == :either ->
        if RuBEAM.Holder.key?(outer.ivars, iv) and I.call(outer, r, [], nil, nil, env) === RuBEAM.Holder.get(outer.ivars, iv),
          do: {nil, RuBEAM.Holder.put(outer, iv, new), :mutated},
          else: if(kind == :maybe, do: {nil, outer, :same}, else: temp_mutation_error(m))

      civ != nil ->
        {nil, RuBEAM.Holder.put(outer, civ, new), :mutated}

      RuBEAM.Holder.key?(outer.ivars, iv) ->
        {nil, RuBEAM.Holder.put(outer, iv, new), :mutated}

      # `relation.first.name << s`: a row, which the relation doesn't keep
      r in ["first", "last"] ->
        {nil, outer, :same}

      # a reader method_missing answers (Rails::Railtie::Configuration's
      # `config.action_dispatch`): back through the writer it answers too.
      # (Not a builtin every object has, which method_missing never sees:
      # `dup.concat(…)` changed a new object. NilClass's are Object's, and a few.)
      I.user_method(outer, r, env.program, true) == nil and I.user_method(outer, "method_missing", env.program, true) != nil and
          not RuBEAM.MethodTables.responds?("NilClass", r) ->
        if kind == :maybe and I.call(outer, r, [], nil, nil, env) === new do
          {nil, outer, :same}
        else
          through_missing(env, outer, r <> "=", new, kind, m)
        end

      # (a writer of its own, `def children=`, isn't called: it may do more than
      # store, like moving nodes in a document. A shim opts in with __back_x=)
      kind == :maybe ->
        {nil, outer, :same}

      true ->
        temp_mutation_error(m)
    end
  end

  # class-level state (class_attribute, singleton readers): through the
  # class's writer; the class value itself doesn't change
  # `rows.last.cells << c`
  def write_through(_env, [_ | _] = outer, r, new, _kind, _m) when r in ["first", "last"] do
    i = if r == "first", do: 0, else: -1
    if Enum.at(outer, i) === new, do: {nil, outer, :same}, else: {nil, List.replace_at(outer, i, new), :mutated}
  end

  def write_through(env, {:class, c} = outer, r, new, kind, m) do
    cond do
      # unchanged (a method guessed mutating by its name): a writer of its own
      # may do more than store (`notifier=` records the subscriptions again)
      kind == :maybe and :persistent_term.get({:rubeam_civar, env.program.main, c, String.to_atom("@" <> r)}, :__rubeam_undef__) === new ->
        {nil, outer, :same}

      I.user_method(outer, r <> "=", env.program, true) != nil ->
        if not unchanged?(outer, r, new, kind, env), do: I.call(outer, r <> "=", [new], nil, nil, env)
        {nil, outer, :same}

      # a delegated reader's hidden writer (Lower.delegate_defs)
      I.user_method(outer, "__back_" <> r <> "=", env.program, true) != nil ->
        if not unchanged?(outer, r, new, kind, env), do: I.call(outer, "__back_" <> r <> "=", [new], nil, nil, env)
        {nil, outer, :same}

      :persistent_term.get({:rubeam_civar, env.program.main, c, String.to_atom("@" <> r)}, :__rubeam_undef__) != :__rubeam_undef__ ->
        set_civar(env.program.main, outer, String.to_atom("@" <> r), new)
        {nil, outer, :same}

      # `def self.auth_classes = @classes ||= {}`
      iv = memo_ivar(:persistent_term.get({:rubeam_memo_readers, env.program.main}, %{}), outer, r, env) ->
        if :persistent_term.get({:rubeam_civar, env.program.main, c, iv}, :__rubeam_undef__) !== new, do: set_civar(env.program.main, outer, iv, new)
        {nil, outer, :same}

      # (`User.first.post.touch`: a row)
      kind == :maybe or r in ["first", "last"] ->
        {nil, outer, :same}

      true ->
        temp_mutation_error(m)
    end
  end

  def write_through(_env, outer, _r, _new, :maybe, _m), do: {nil, outer, :same}
  def write_through(_env, _outer, _r, _new, _kind, m), do: temp_mutation_error(m)

  @doc """
  `cart.entries << x`, `h.keys.sort!`: through a variable, a name that core methods have too. What a plain reader gives
  goes back into its ivar; a core value's answer, or a method's that makes one, is new, and nothing else holds it.
  """
  def write_held(_env, outer, _r, _new, kind) when kind not in [:mutated, :maybe], do: {nil, outer, kind}

  def write_held(env, %Obj{} = outer, r, new, _kind) do
    case held_ivar(env, outer.class, outer.class, r) do
      iv when iv in [nil, :none] -> {nil, outer, :same}
      iv -> if(RuBEAM.Holder.get(outer.ivars, iv) === new, do: {nil, outer, :same}, else: {nil, RuBEAM.Holder.put(outer, iv, new), :mutated})
    end
  end

  def write_held(env, {:class, c} = outer, r, new, _kind) do
    iv = held_ivar(env, c, outer, r)
    if iv not in [nil, :none] and :persistent_term.get({:rubeam_civar, env.program.main, c, iv}, :__rubeam_undef__) !== new, do: set_civar(env.program.main, outer, iv, new)
    {nil, outer, :same}
  end

  def write_held(_, outer, _, _, _), do: {nil, outer, :same}

  # (the first class that defines it decides)
  defp held_ivar(env, c, key, r) do
    RuBEAM.MethodCache.static(env.program, {:held_ivar, key, r}, fn ->
      memo = :persistent_term.get({:rubeam_memo_readers, env.program.main}, %{})
      Enum.find_value(RuBEAM.Values.ancestors(c, env.program), &memo[{:held, if(is_tuple(key), do: {:class, &1}, else: &1), r}])
    end)
  end

  # What the reader answers is what would be stored: asked, as the ivar behind it
  # may have another name. (`x.except(@model.inheritance_column)` reset the
  # model's schema through `inheritance_column=`, each time.)
  defp unchanged?(outer, r, new, kind, env),
    do: kind == :maybe and I.user_method(outer, r, env.program, true) != nil and I.call(outer, r, [], nil, nil, env) === new

  defp memo_ivar(memo, %Obj{class: c}, r, env) do
    RuBEAM.MethodCache.static(env.program, {:memo_ivar, c, r}, fn ->
      Enum.find_value(RuBEAM.Values.ancestors(c, env.program), &memo[{&1, r}])
    end)
  end

  defp memo_ivar(memo, {:class, c}, r, env) do
    RuBEAM.MethodCache.static(env.program, {:memo_ivar, {:class, c}, r}, fn ->
      Enum.find_value(RuBEAM.Values.ancestors(c, env.program), &memo[{{:class, &1}, r}])
    end)
  end

  def memo_error(iv, method) do
    RubyError.raise!(
      "ImmutableError",
      "can't store into #{iv}[...] in '#{method}': here self is a value the method can't change, so the entry would be lost. " <>
        "Keep the cache at class level, or make the class a holder (include RuBEAM::Holder)"
    )
  end

  def const_write_back(main, name, new), do: put_const(main, name, new)

  # a constant whose name isn't known where it's changed
  def const_changed_error(name),
    do: RubyError.raise!("ImmutableError", "can't call '#{name}' on this constant: the change would be lost. Build the value before assigning the constant")

  def temp_mutation_error(name),
    do: RubyError.raise!("ImmutableError", "can't call '#{name}' on a temporary value: there's no variable to rebind. Assign the result instead")

  def captured_error(name) do
    RubyError.raise!(
      "ImmutableError",
      "can't reassign '#{name}' inside a block: blocks capture values, not variables. " <>
        "Return a value instead (map / reduce / sum / tally / group_by)"
    )
  end

  # a block's changes to the variables around it, for the call it was given to
  # to hand back. When that call is over (a block kept in an ivar, or run by
  # another thread) nothing would read them: said, not lost.
  def box_put(ref, vars, old, names) do
    if Process.get(ref) != nil do
      Process.put(ref, vars)
    else
      at = Enum.find(0..(tuple_size(vars) - 1), &(elem(old, &1) !== elem(vars, &1)))
      kept_error(Enum.at(names, at))
    end
  end

  @doc "`break` out of a core method that changes its receiver: what it had changed by then isn't known here"
  def broke_off(%Obj{ivars: iv} = o, _name, val) when not is_map_key(iv, :__value__), do: {val, o, :same}

  # (nothing is changed before these call their block, or until it's done)
  def broke_off(o, name, val) when name in ["delete", "gsub!", "sub!"], do: {val, o, :same}

  def broke_off(_, name, _) do
    RubyError.raise!(
      "NotImplementedError",
      "can't break out of #{name}'s block here: what #{name} changed before it would be lost. " <>
        "Find where to stop first (`list.index { … }`), or build a new value"
    )
  end

  defp kept_error("__self__"), do: kept_error("self")

  defp kept_error(name) do
    RubyError.raise!(
      "ImmutableError",
      "can't change '#{name}' in a block that runs after the call it was given to has returned (or in another thread): " <>
        "it has a copy, and the change would be lost. Keep the state in an object with `include RuBEAM::Holder`"
    )
  end

  def block_ivar_error(name) do
    RubyError.raise!(
      "ImmutableError",
      "can't assign #{name} here: a block holds a copy of self, so there's no variable to rebind. " <>
        "Mutate in a method body, or return a copy with `with(#{String.trim_leading(name, "@")}: ...)`"
    )
  end

  def ivar_error(name) do
    attr = String.trim_leading(name, "@")

    RubyError.raise!(
      "ImmutableError",
      "can't assign #{name} outside initialize: objects are immutable. Return a copy with `with(#{attr}: ...)`"
    )
  end

  # Class-level instance variables (`@x` in class methods and class/module bodies,
  # `class << self; attr_accessor`) are the program's shared mutable state, as in
  # Ruby: kept in persistent_term so every process (e.g. every request) sees them.
  # Writes are expensive on the BEAM (a global scan), which suits configuration
  # and memoization: written rarely, read often.
  def civar(main, {:class, c}, name), do: :persistent_term.get({:rubeam_civar, main, c, name}, nil)
  def civar(_main, %Obj{ivars: iv}, name), do: RuBEAM.Holder.get(iv, name)
  def civar(_main, _, _), do: nil

  @doc "the class of `line` (a class, then what it includes and inherits from) that has the class variable, the furthest; the class itself when none has"
  def cvar_class(main, [own | _] = line, name),
    do: {:class, line |> Enum.reverse() |> Enum.find(own, &(:persistent_term.get({:rubeam_civar, main, &1, name}, :__unset) != :__unset))}

  @doc "whether it was set, to nil too (`return @x if defined?(@x)`)"
  def civar?(main, {:class, c}, name), do: :persistent_term.get({:rubeam_civar, main, c, name}, :__unset) != :__unset
  def civar?(_main, %Obj{ivars: iv}, name), do: RuBEAM.Holder.key?(iv, name)
  def civar?(_main, _, _), do: false

  @doc "a class_attribute's box ([value]) on the class or the nearest superclass up to `owner`, or nil"
  def class_attr(main, {:class, c} = k, box, owner, env) do
    case :persistent_term.get({:rubeam_civar, main, c, box}, nil) do
      nil when c == owner -> nil
      nil -> class_attr(main, superclass(k, env), box, owner, env)
      b -> b
    end
  end

  def class_attr(_main, _k, _box, _owner, _env), do: nil

  # (from the class table: the builtin call, once a level, was most of the walk)
  defp superclass({:class, c} = k, env) do
    case env.program.classes do
      %{^c => %{superclass: s}} -> s && {:class, s}
      _ -> Builtins.call(k, :superclass, "superclass", [], nil, env)
    end
  end

  def set_civar(main, {:class, c}, name, v) do
    key = {:rubeam_civar, main, c, name}
    # (a setting changed for every process: Native.Notify's kept answers may
    # depend on it, as a logger's level)
    old = :persistent_term.get(key, :__unset)

    if old !== v do
      :persistent_term.put(key, RuBEAM.Kept.keep(RuBEAM.Native.SharedMap.share(v)))
      RuBEAM.Kept.replaced(old)
      RuBEAM.Native.Notify.bump()
    end

    v
  end

  def set_civar(_main, _self, name, _v), do: ivar_error(Atom.to_string(name))

  @doc "a value-class instance (`class X < String`) built from new's arguments, as the builtin new would"
  def value_init(_env, obj, _base, [], nil, nil), do: obj

  def value_init(env, %Obj{} = obj, base, args, kw, blk),
    do: RuBEAM.Builtins.put_value(obj, RuBEAM.Builtins.new_builtin(base, wk(args, kw || []), blk, env))

  def kw_uniq(pairs), do: Enum.reduce(pairs, [], fn {k, v}, acc -> Values.h_put(acc, k, v) end)

  def kw_or_nil([]), do: nil
  def kw_or_nil(kw), do: kw

  def set_tvar(owner, name, v) do
    PD.put({:rubeam_tvar, owner, name}, {:set, v})
    v
  end

  @doc "thread_mattr_accessor: per process, defaulting to the class-level default"
  def tvar(main, owner, name) do
    case PD.get({:rubeam_tvar, owner, name}) do
      {:set, v} -> v
      nil -> civar(main, {:class, owner}, String.to_atom("@@__thread_default_" <> name))
    end
  end

  def ivar(%Obj{ivars: iv}, name), do: RuBEAM.Holder.get(iv, name)
  # name is an atom (:"@x"), resolved at compile time
  def ivar(_, _), do: nil

  def raise_error(class, msg), do: RubyError.raise!(class, msg)

  # --- values --------------------------------------------------------------
  def to_s(_env, s) when is_binary(s), do: s
  def to_s(_env, i) when is_integer(i), do: Integer.to_string(i)
  def to_s(env, v), do: I.to_s(v, env)

  @doc "a big array literal, compiled as functions of a part each"
  def array_parts(parts), do: Enum.flat_map(parts, & &1.())

  def to_list(v), do: Values.to_list(v)
  def splat(env, v), do: I.splat(v, env)

  def hash(pairs), do: Values.from_pairs(pairs)

  @doc "keyword arguments, or the pairs of a literal, as the Hash they are"
  def kw_hash(nil), do: {:hash, []}
  def kw_hash(pairs), do: Values.mh({:hash, pairs})

  def kw_args(none) when none in [nil, []], do: []
  def kw_args(pairs), do: [Values.mh({:hash, pairs})]

  @doc "`**other`: an object gives its to_hash (`User.create!(**params, role: :bot)`)"
  def hash_merge(env, pairs, %Obj{ivars: ivars} = o) when not is_map_key(ivars, :__value__), do: hash_merge(pairs, RuBEAM.Builtins.as_hash(o, env))
  def hash_merge(_env, pairs, other), do: hash_merge(pairs, other)

  def hash_merge([], {:hash, other}), do: other
  def hash_merge(pairs, {:hash, other}), do: elem(Values.hn(Values.merge_pairs({:hash, pairs}, other)), 1)
  # `**options` of a hash with a default, or of a Hash subclass's instance: its entries
  def hash_merge(pairs, {:dhash, other, _}), do: hash_merge(pairs, {:hash, Values.held(other)})
  def hash_merge(pairs, {:mhash, _, _} = h), do: hash_merge(pairs, Values.hn(h))
  def hash_merge(pairs, %Obj{ivars: %{__value__: v}}) when elem(v, 0) in [:hash, :dhash, :mhash], do: hash_merge(pairs, v)
  def hash_merge(pairs, nil), do: pairs
  def hash_merge(_pairs, other), do: RubyError.raise!("TypeError", "no implicit conversion of #{Values.class_of(other)} into Hash")

  # Block argument normalisation (procs are lenient; auto-splat a single array).
  def plain_string(%Obj{ivars: %{__value__: s}}) when is_binary(s), do: s
  def plain_string(s), do: s

  def arg1([x | _]), do: x
  def arg1([]), do: nil

  # `a, b = v`, `|a, b|` given one object: its to_ary, if it has one (a relation's
  # records). `env` is a function, called only for an object
  defp elements(%Obj{ivars: iv} = o, env) when not is_map_key(iv, :__value__) do
    env = env.()

    if I.call(o, "respond_to?", [{:sym, "to_ary"}, true], nil, nil, env) == true do
      case I.call(o, "to_ary", [], nil, nil, env) do
        l when is_list(l) -> l
        nil -> [o]
        x -> RubyError.raise!("TypeError", "can't convert #{Values.shown_class(o.class)} into Array (#{Values.shown_class(o.class)}#to_ary gives #{Values.shown_class(Values.class_of(x))})")
      end
    else
      [o]
    end
  end

  defp elements(v, _), do: [v]

  def block_args([%Obj{} = o], n, env) when n > 1, do: block_args(elements(o, env), n)
  def block_args(args, n, _), do: block_args(args, n)

  def block_args(args, n) do
    args =
      case args do
        [l] when is_list(l) and n > 1 -> l
        # an instance of a class that extends Array
        [%Obj{ivars: %{__value__: l}}] when is_list(l) and n > 1 -> l
        _ -> args
      end

    pad(args, n)
  end

  def lambda_args(args, n) do
    if length(args) != n,
      do: RubyError.raise!("ArgumentError", "wrong number of arguments (given #{length(args)}, expected #{n})"),
      else: args
  end

  defp pad(args, n) do
    len = length(args)

    cond do
      len == n -> args
      len > n -> Enum.take(args, n)
      true -> args ++ List.duplicate(nil, n - len)
    end
  end

  def mlhs(v, n, _) when is_list(v), do: pad(v, n)
  def mlhs(%Obj{ivars: %{__value__: _}} = v, n, _), do: mlhs(v, n)
  def mlhs(v, n, env), do: v |> elements(env) |> pad(n)

  def mlhs(v, n) when is_list(v), do: pad(v, n)
  def mlhs(%Obj{ivars: %{__value__: v}}, n) when is_list(v), do: pad(v, n)
  def mlhs(v, n), do: pad([v], n)

  @doc "`{ |a, *rest| }`: a lone array is taken apart, as for `|a, b|` (not for `|*rest|`)"
  def block_rest([%Obj{} = o], n, env) when n > 0, do: block_rest(elements(o, env), n)
  def block_rest(args, n, _), do: block_rest(args, n)

  def block_rest([l], n) when is_list(l) and n > 0, do: mlhs_rest(l, n)
  def block_rest([%Obj{ivars: %{__value__: l}}], n) when is_list(l) and n > 0, do: mlhs_rest(l, n)
  def block_rest(args, n), do: mlhs_rest(args, n)

  def mlhs_rest(%Obj{ivars: %{__value__: _}} = v, n, _), do: mlhs_rest(v, n)
  def mlhs_rest(%Obj{} = v, n, env), do: v |> elements(env) |> mlhs_rest(n)
  def mlhs_rest(v, n, _), do: mlhs_rest(v, n)

  def mlhs_rest(%Obj{ivars: %{__value__: v}}, n) when is_list(v), do: mlhs_rest(v, n)

  def mlhs_rest(v, n) do
    l = if is_list(v), do: v, else: [v]
    {heads, rest} = Enum.split(l, n)
    pad(heads, n) ++ [rest]
  end

  # --- method binding (general shape) ----------------------------------------
  @undef :__rubeam_undef__
  def undef, do: @undef

  def bind(name, args, kw, nreq, nopt, rest?, kw?) do
    {args, kw} = if not kw? and kw != nil, do: {args ++ [kw_hash(kw)], nil}, else: {args, kw}
    n = length(args)

    if n < nreq or (not rest? and n > nreq + nopt) do
      expected =
        cond do
          rest? -> "#{nreq}+"
          nopt > 0 -> "#{nreq}..#{nreq + nopt}"
          true -> "#{nreq}"
        end

      RubyError.raise!("ArgumentError", "wrong number of arguments (given #{n}, expected #{expected}) in '#{name}'")
    end

    {fixed, rest} = Enum.split(args, nreq + nopt)
    fixed = fixed ++ List.duplicate(@undef, nreq + nopt - length(fixed))
    {fixed, rest, kw || []}
  end

  @doc "`def m(a, b = 1, *r, z)`: the last ones are of the rest here (RuBEAM.Desugar), and come before an optional one"
  def bind_posts(name, args, kw, nreq, nopt, posts, open?, kw?) do
    {args, kw} = if not kw? and kw != nil, do: {args ++ [kw_hash(kw)], nil}, else: {args, kw}
    n = length(args)
    least = nreq + posts

    if n < least or (not open? and n > least + nopt),
      do: arity_error(name, n, "#{least}#{if(open?, do: "+", else: if(nopt > 0, do: "..#{least + nopt}"))}")

    given = min(nopt, n - least)
    {fixed, rest} = Enum.split(args, nreq + given)
    {fixed ++ List.duplicate(@undef, nopt - given), rest, kw || []}
  end

  @doc """
  The argument at a position, as a method with parameters after optional ones leaves it (`def m(a, b = 1, h)`): what
  was given says which parameter that is. One that the method assigned is as it was passed.
  """
  def post_out(args, kw, kw?, i, nreq, opts, posts) do
    at = post_at(args, kw, kw?, i, length(posts))
    left = if at >= 0, do: Enum.at(posts, at), else: Enum.at(opts, i - nreq)
    if left === @undef, do: list_at(args, i), else: left
  end

  @doc "which of the parameters after the optional ones has the argument at position i (negative: none)"
  def post_at(args, kw, kw?, i, nposts), do: i - (length(args) + if(kw != nil and not kw?, do: 1, else: 0) - nposts)

  def check_kw(pairs, known) do
    case for({{:sym, k}, _} <- pairs, k not in known, do: k) do
      [] -> :ok
      [u | _] -> RubyError.raise!("ArgumentError", "unknown keyword: :#{u}")
    end
  end

  @doc "`**opts`: the keyword arguments not named by the method, as a Hash"
  # (in the order given: `tag.input("required" => …, selected: …)` writes the attributes in that order)
  def kw_rest(pairs, known), do: Values.mh({:hash, Enum.reject(pairs, fn {k, _} -> match?({:sym, _}, k) and elem(k, 1) in known end)})

  def kwget(pairs, name) do
    case List.keyfind(pairs, {:sym, name}, 0) do
      {_, v} -> {:ok, v}
      nil -> :error
    end
  end

  def missing_kw(name), do: RubyError.raise!("ArgumentError", "missing keyword: :#{name}")

  def arity_error(name, given, expected),
    do: RubyError.raise!("ArgumentError", "wrong number of arguments (given #{given}, expected #{expected}) in '#{name}'")

  def type_error(name, sig, args) do
    got = Enum.map_join(args, ", ", &Values.class_of/1)
    RubyError.raise!("TypeError", "#{name} expects #{sig}, got (#{got})")
  end

  def return_type_error(name, sig, v),
    do: RubyError.raise!("TypeError", "#{name} must return #{sig}, returned #{Values.class_of(v)}")

  # --- objects -----------------------------------------------------------
  def default_init(_env, %Obj{class: "Class"}, [{:class, base} | _], _kw), do: I.class_at_run_time!(base)

  def default_init(env, obj, args, kw), do: I.default_init(obj, args, kw, env)

  def super_default_init(env, self, sup, args, kw, nil), do: super_default_init(env, self, sup, args, kw)

  # `super() { |h, k| @parent[k] }` in a Hash subclass's initialize
  # (ActiveSupport::InheritableOptions): the block is the hash's default, and
  # what the hash holds already stays
  def super_default_init(env, %Obj{ivars: %{__value__: v}} = self, sup, args, kw, blk) do
    base = RuBEAM.Values.value_base(sup, env.program) || RuBEAM.Values.class_of(v)

    new =
      case {RuBEAM.Builtins.new_builtin(base, wk(args, kw || []), blk, env), v} do
        {{:dhash, [], d}, {:hash, p}} -> {:dhash, p, d}
        {{:dhash, [], d}, {:mhash, _, _} = h} -> {:dhash, h, d}
        {{:dhash, [], d}, {:dhash, p, _}} -> {:dhash, p, d}
        {n, _} -> n
      end

    RuBEAM.Builtins.put_value(self, new)
  end

  def super_default_init(env, self, sup, args, kw, _blk), do: super_default_init(env, self, sup, args, kw)

  # `super(str)` from a String/Array/Hash subclass's initialize: the builtin
  # initialize sets the wrapped value
  def super_default_init(env, %Obj{ivars: %{__value__: v}} = self, sup, args, kw) when args != [] or kw not in [nil, []] do
    base = RuBEAM.Values.value_base(sup, env.program) || RuBEAM.Values.class_of(v)
    RuBEAM.Builtins.put_value(self, RuBEAM.Builtins.new_builtin(base, wk(args, kw || []), nil, env))
  end

  # (`super()` in a Hash or Array subclass's initialize, as HashWithIndifferentAccess
  # does: the builtin's constructor given nothing leaves the value as it is)
  def super_default_init(_env, %Obj{ivars: %{__value__: _}} = self, _sup, [], nil), do: self

  def super_default_init(env, %Obj{} = self, sup, args, kw) do
    base = I.default_init(%Obj{class: sup}, args, kw, env)
    # an exception without a message is named after its own class, not sup
    base = if base.ivars[:__message] == sup and args in [[], [nil]], do: %{base | ivars: %{base.ivars | __message: self.class}}, else: base
    %{self | ivars: RuBEAM.Holder.merge(self.ivars, base.ivars)}
  end

  # --- constants ---------------------------------------------------------
  # Kept under the name's atom, which compiled code holds (const_at): hashing
  # the name as a string, on every read, took half of it. A name that is no
  # atom (`const_get(params[:x])`) is no constant's, and doesn't become one.
  defp const_read(main, name) do
    case RuBEAM.Values.existing_atom(name) do
      nil -> @undef
      a -> :persistent_term.get({main, a}, @undef)
    end
  end

  @doc "const_get by the name's atom, as the compiler writes it"
  def const_at(main, a) do
    case :persistent_term.get({main, a}, @undef) do
      @undef -> const_get(main, Atom.to_string(a))
      v -> v
    end
  end

  def const_set(main, name, v) do
    now = const_read(main, name)

    if now != @undef do
      # (a class body's local variable is a hidden constant: Namespaces.locals_to_consts. In a branch that wasn't taken
      # it has the value it had)
      case now !== v and Regex.run(~r/\A(?:(.*)::)?LOCAL__(\w+?)__\w+\z/, name) do
        false ->
          if String.contains?(name, "LOCAL__"), do: :same, else: RubyError.raise!("ImmutableError", "constant #{name} is already defined; constants can't be reassigned")

        [_, in_class, l] ->
          RubyError.raise!("ImmutableError", "the local variable #{l} of #{if in_class == "", do: "the program", else: in_class}'s body is assigned again after a block that may run later (a method's, a lambda) has read it, " <>
            "and the block would have the old value. Give the new value a variable of its own")

        nil ->
          RubyError.raise!("ImmutableError", "constant #{name} is already defined; constants can't be reassigned")
      end
    end

    put_const(main, name, v)
    v
  end

  @doc "a constant that a statement before has set, or not"
  def const_published(main, name), do: (v = const_read(main, name); if(v == @undef, do: nil, else: v))

  # A constant Hash of many pairs keeps a map of them beside it, for
  # `CONST[key]` (const_aref): Rack::Headers::KNOWN_HEADERS, 150 pairs, is read
  # eight times a request, and a scan of it costs ~400 ns
  @hidx_min 16
  # (only here are constants written, so the index is the constant's: it is
  # dropped first, and a read between the two writes scans the pairs)
  @doc "sets a constant, whether or not it has a value"
  def put_const(main, name, v) do
    v = RuBEAM.Kept.keep(RuBEAM.Native.SharedMap.share(v))
    ikey = {main, :hidx, name}
    if :persistent_term.get(ikey, nil), do: :persistent_term.erase(ikey)
    key = {main, String.to_atom(name)}
    old = :persistent_term.get(key, nil)
    :persistent_term.put(key, v)
    if old == nil, do: RuBEAM.MethodCache.constant_added()
    # (`ROWS.clear`: the records that were in it may be nobody's)
    if old != nil, do: RuBEAM.Kept.replaced(old)
    RuBEAM.Native.Notify.bump()

    case v do
      {:hash, pairs} when length(pairs) >= @hidx_min -> :persistent_term.put(ikey, :maps.from_list(pairs))
      _ -> :ok
    end
  end

  @doc """
  A sealed read of a Hash that came from constant `name` (`MIME_TYPES.fetch(ext,
  nil)`): through the constant's map when it has one and `r` is still its value,
  else as any core call. Rack::Mime.mime_type scanned 650 pairs: 5.2 µs.
  """
  def const_hash(main, name, r, ma, nm, args, env) do
    with {:hash, pairs} <- r,
         {:ok, v} <- const_hash_read(const_hash_index(main, name, r) || pairs, ma, args) do
      v
    else
      _ -> core_call(r, ma, nm, args, nil, env)
    end
  end

  defp const_hash_index(main, name, r) do
    case :persistent_term.get({main, :hidx, name}, nil) do
      nil -> nil
      m -> if const_read(main, name) === r, do: m
    end
  end

  defp const_hash_read(m, :"[]", [k]) when is_map(m), do: {:ok, Map.get(m, k)}
  defp const_hash_read(m, :fetch, [k]) when is_map(m), do: (case m do %{^k => v} -> {:ok, v}; _ -> :raise end)
  defp const_hash_read(m, :fetch, [k, d]) when is_map(m), do: {:ok, Map.get(m, k, d)}
  defp const_hash_read(m, q, [k]) when is_map(m) and q in [:key?, :has_key?, :include?, :member?], do: {:ok, is_map_key(m, k)}
  defp const_hash_read(p, :"[]", [k]), do: {:ok, (case Values.h_find(p, k) do {_, v} -> v; nil -> nil end)}
  defp const_hash_read(p, :fetch, [k]), do: (case Values.h_find(p, k) do {_, v} -> {:ok, v}; nil -> :raise end)
  defp const_hash_read(p, :fetch, [k, d]), do: {:ok, (case Values.h_find(p, k) do {_, v} -> v; nil -> d end)}
  defp const_hash_read(p, q, [k]) when q in [:key?, :has_key?, :include?, :member?], do: {:ok, Values.h_key?(p, k)}
  defp const_hash_read(_, _, _), do: :other

  @doc "`CONST[key]` of a constant that is a Hash with no default (its pairs)"
  def const_aref(main, name, pairs, k) do
    case :persistent_term.get({main, :hidx, name}, nil) do
      nil ->
        case Values.h_find(pairs, k) do
          {_, v} -> v
          nil -> nil
        end

      m ->
        case m do
          %{^k => v} -> v
          _ -> nil
        end
    end
  end

  # Module-body constant building (see Namespaces): rebinding is allowed only
  # for these hoisted statements, which run before anything can read the value.
  def const_mutate(env, main, name, op, args) do
    old = const_get(main, name)
    {ret, new, _} = mutating(env, old, op, args, nil, nil)
    # (a call that left it as it was writes nothing: a put makes the VM scan every process)
    if new !== old, do: put_const(main, name, new)
    ret
  end

  def const_get(main, name) do
    case const_read(main, name) do
      @undef ->
        case :persistent_term.get({main, :lazy, name}, nil) do
          nil -> RubyError.raise!("NameError", "uninitialized constant #{name}")
          _ -> const_force(main, name)
        end

      v ->
        v
    end
  end

  @doc "a constant's initializer, run when first read (or at its own statement)"
  def const_lazy(main, name, f) do
    if const_read(main, name) == @undef, do: (:persistent_term.put({main, :lazy, name}, f); RuBEAM.MethodCache.constant_added())
    :ok
  end

  def const_set?(main, name), do: const_read(main, name) != @undef or const_pending?(main, name)

  @doc "whether a constant has an initializer that hasn't run yet"
  def const_pending?(main, name), do: const_read(main, name) == @undef and :persistent_term.get({main, :lazy, name}, nil) != nil

  def const_force(main, name) do
    case const_read(main, name) do
      @undef ->
        case :persistent_term.get({main, :lazy, name}, nil) do
          nil ->
            RubyError.raise!("NameError", "uninitialized constant #{name}")

          f ->
            # a cycle (A's initializer reads A) is an ordinary uninitialized constant
            if PD.get({:rubeam_forcing, name}), do: RubyError.raise!("NameError", "uninitialized constant #{name}")
            PD.put({:rubeam_forcing, name}, true)

            v =
              try do
                f.()
              catch
                kind, e ->
                  # (it's tried again at the next read: what was kept as missing meanwhile isn't)
                  RuBEAM.MethodCache.constant_added()
                  :erlang.raise(kind, e, __STACKTRACE__)
              after
                PD.delete({:rubeam_forcing, name})
              end

            put_const(main, name, v)
            v
        end

      v ->
        v
    end
  end

  # --- case / rescue -------------------------------------------------------
  @doc "is_a? for what the compiler's inline test of class `c` said no to"
  # (only an object can be a subclass's instance)
  # (c: a class, never a module)
  def other_is_a?(%Obj{mod: m, class: own} = v, ca, c, env) when m != nil do
    case m.__is__(own, ca) do
      nil -> Values.is_a?(v, c, env.program)
      known -> known
    end
  end

  def other_is_a?(%Obj{} = v, _, c, env), do: Values.is_a?(v, c, env.program)
  def other_is_a?(_, _, _, _), do: false

  # (`when Type::Binary::Data`: a class without a `===` of its own is the
  # builtin's is_a?, without the class-level method_missing check and the
  # builtin dispatch: 6 a query, in type_cast and serialize)
  def case_eq(%{program: %{main: _} = p} = env, {:class, c} = pat, v) do
    case I.user_method(pat, "===", p, false) do
      nil -> Values.is_a?(v, c, p)
      m -> Values.truthy(I.invoke_value(m, pat, [v], nil, nil, env))
    end
  end

  def case_eq(env, pat, v), do: Values.truthy(call(env, pat, "===", [v], nil, nil))

  def exc_match?(env, exc, classes), do: Enum.any?(classes, &Values.is_a?(exc, &1, env.program))

  @doc "A rescue list with splats or class values -> class names"
  def rescue_names(items) do
    Enum.flat_map(items, fn
      {:splat, xs} -> Enum.map(Values.to_list(xs), &rescue_name/1)
      x -> [rescue_name(x)]
    end)
  end

  defp rescue_name(n) when is_binary(n), do: n
  defp rescue_name({:class, n}), do: n
  defp rescue_name(_), do: RubyError.raise!("TypeError", "class or module required for rescue clause")

  # ------------------------------------------------------------------
  # Vec-mode locals. The compiler keeps some array locals as vecs: a tuple when
  # small, a persistent vector (RuBEAM.PVec) beyond that. A vec never leaves its variable: every
  # read outside these functions goes through unvec/1. Each function falls back
  # to normal dispatch when the variable holds something else (e.g. a String).
  # ------------------------------------------------------------------
  # Receivers c_iter can loop over directly (checked once per loop).
  def iterable?(r) when is_list(r), do: true
  def iterable?({:range, a, b, _}) when is_integer(a) and is_integer(b), do: true
  def iterable?({:hash, _}), do: true
  def iterable?({:dhash, _, _}), do: true
  # an instance of `class X < Hash` (or Array) without its own each: its value
  def iterable?(%Obj{ivars: %{__value__: v}, mod: m}) when m != nil, do: not exported?(m, :rb_each) and iterable?(v)
  def iterable?(_), do: false

  def hash?({:hash, _}), do: true
  def hash?({:dhash, _, _}), do: true
  def hash?(_), do: false

  def vec?({:vt, _}), do: true
  def vec?({:pv, _, _, _}), do: true
  def vec?(_), do: false

  # Two physical forms: {:vt, tuple} for small arrays (O(1) reads, cheap copies)
  # and a 32-way persistent vector beyond @small elements (2–3 elem calls per
  # read, one 32-tuple copied per level on write).
  @small 32
  defguard is_vec(a) when is_tuple(a) and (elem(a, 0) == :vt or elem(a, 0) == :pv)

  alias RuBEAM.PVec

  def to_vec(l) when is_list(l) and length(l) <= @small, do: {:vt, List.to_tuple(l)}
  def to_vec(l) when is_list(l), do: PVec.from_list(l)
  def to_vec(x), do: x

  @doc """
  ActiveSupport's `blank?` for a core value (Compiler.core_blank): nil, false,
  an empty String/Array/Hash/Symbol or a string of whitespace ([[:space:]]).
  """
  def blank?(nil), do: true
  def blank?(false), do: true
  def blank?(true), do: false
  def blank?(n) when is_number(n), do: false
  def blank?(l) when is_list(l), do: l == []
  def blank?({:hash, p}), do: p == []
  def blank?({:dhash, p, _}), do: Values.held_size(p) == 0
  def blank?({:mhash, m, _}), do: map_size(m) == 0
  def blank?({:sym, s}), do: s == ""
  def blank?(""), do: true
  def blank?(<<c, _::binary>>) when c > 32 and c < 128, do: false
  def blank?(s) when is_binary(s), do: str_blank?(s)

  defp str_blank?(<<c, rest::binary>>) when c == 32 or (c >= 9 and c <= 13), do: str_blank?(rest)
  defp str_blank?(<<>>), do: true
  defp str_blank?(<<c, _::binary>>) when c < 128, do: false

  # (Onigmo's [[:space:]] past ASCII; a string that isn't UTF-8 has none)
  defp str_blank?(<<c::utf8, rest::binary>>)
       when c in [0x85, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000] or (c >= 0x2000 and c <= 0x200A),
       do: str_blank?(rest)

  defp str_blank?(_), do: false

  @doc """
  A call on an instance variable compiled as a read (Compiler.c_typed_ivar_call):
  the value, when the call left the receiver and its arguments as they were.
  When it changed them, the guess from the values the program assigns the
  variable was wrong, and the change can't be stored back: an error, not a lost
  write.
  """
  def typed_unchanged!({v, r2, outs}, r, args, pos, iv, name) do
    if r2 === r and Enum.map(outs, &unvec/1) == Enum.map(pos, &unvec(list_at(args, &1))) do
      v
    else
      RubyError.raise!(
        "RuntimeError",
        cond do
          String.starts_with?(to_string(iv), "@") ->
            "#{iv}.#{name} changed #{iv} (a #{Values.class_of(r)}), but was compiled as a read: every value the program " <>
              "assigns #{iv} is of a class whose #{name} changes nothing. Something set #{iv} another way (instance_variable_set " <>
              "with a computed name?), or an RBS comment (`#: T`) gives it a type it doesn't have; assign it with a plain `#{iv} = …` " <>
              "or correct the comment"

          String.match?(to_string(iv), ~r/^[A-Z]/) ->
            "#{iv}.#{name} changed #{iv} (a #{Values.class_of(r)}), but was compiled as a read: every value the program " <>
              "assigns #{iv} is of a class whose #{name} changes nothing. Something set it another way (const_set?)"

          iv == "self" ->
            "#{name} changed self (a #{Values.class_of(r)}), but was compiled as a read: no class of the program that it can be " <>
              "has a #{name} that changes it. Define #{name} in the class itself, not at run time (define_method, class_eval)"

          true ->
            "#{iv}.#{name} changed #{iv} (a #{Values.class_of(r)}), but was compiled as a read: the method's RBS comment " <>
              "(`#: (…) -> …`) gives parameter #{iv} a type whose #{name} changes nothing. Correct the comment"
        end
      )
    end
  end

  def unvec({:vt, t}), do: Tuple.to_list(t)
  def unvec({:pv, _, _, _} = a), do: PVec.to_list(a)
  def unvec(x), do: x

  defp promote({:vt, t}), do: PVec.from_list(Tuple.to_list(t))

  def vget(_env, {:vt, t}, i) when is_integer(i) do
    n = tuple_size(t)
    i = if i < 0, do: i + n, else: i
    if i >= 0 and i < n, do: elem(t, i), else: nil
  end

  def vget(_env, {:pv, n, _, _} = a, i) when is_integer(i) do
    i = if i < 0, do: i + n, else: i
    if i >= 0 and i < n, do: PVec.get(a, i), else: nil
  end

  # (sealed: RuBEAM.Sealed)
  def vget(_env, {:hash, p}, k), do: (case Values.h_find(p, k) do {_, v} -> v; nil -> nil end)
  def vget(env, a, i), do: call(env, unvec(a), :"[]", "[]", [i], nil, nil)

  # -> {assigned_value, new_var_value}
  def vset(env, {:vt, t} = a, i, v) when is_integer(i) do
    n = tuple_size(t)
    j = if i < 0, do: i + n, else: i

    cond do
      j < 0 -> RubyError.raise!("IndexError", "index #{i} too small for array; minimum: -#{n}")
      j < n -> {v, {:vt, put_elem(t, j, v)}}
      j == n and n < @small -> {v, {:vt, :erlang.append_element(t, v)}}
      true -> vset(env, promote(a), i, v)
    end
  end

  def vset(_env, {:pv, n, _, _} = a, i, v) when is_integer(i) do
    j = if i < 0, do: i + n, else: i
    if j < 0, do: RubyError.raise!("IndexError", "index #{i} too small for array; minimum: -#{n}")
    {v, PVec.set_any(a, j, v)}
  end

  def vset(env, a, i, v) do
    {ret, new, _} = mutating(env, unvec(a), "[]=", [i, v], nil, nil)
    {ret, to_vec(new)}
  end

  def vpush(_env, {:vt, t}, x) when tuple_size(t) < @small, do: {:vt, :erlang.append_element(t, x)}
  def vpush(env, {:vt, _} = a, x), do: vpush(env, promote(a), x)
  def vpush(_env, {:pv, _, _, _} = a, x), do: PVec.push(a, x)

  def vpush(env, a, x) do
    {_, new, _} = mutating(env, a, "<<", [x], nil, nil)
    to_vec(new)
  end

  # -> {popped, new_var_value}
  def vpop(_env, {:vt, t} = a) do
    case tuple_size(t) do
      0 -> {nil, a}
      n -> {elem(t, n - 1), {:vt, :erlang.delete_element(n, t)}}
    end
  end

  def vpop(_env, {:pv, 0, _, _} = a), do: {nil, a}
  def vpop(_env, {:pv, _, _, _} = a), do: PVec.pop(a)

  def vpop(env, a) do
    {ret, new, _} = mutating(env, unvec(a), "pop", [], nil, nil)
    {ret, to_vec(new)}
  end

  def vcall(_env, {:vt, t}, n) when n in ["size", "length"], do: tuple_size(t)
  def vcall(_env, {:pv, size, _, _}, n) when n in ["size", "length"], do: size
  def vcall(env, a, "empty?") when is_vec(a), do: vcall(env, a, "size") == 0
  def vcall(env, a, "first") when is_vec(a), do: vget(env, a, 0)
  def vcall(env, a, "last") when is_vec(a), do: vget(env, a, -1)
  def vcall(env, a, n), do: call(env, unvec(a), n, [], nil, nil)
end
