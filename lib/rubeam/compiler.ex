defmodule RuBEAM.Compiler do
  @moduledoc """
  Compiles a RuBEAM AST to Elixir quoted code and loads it with `Code.compile_quoted/2`.

    * each class      -> a module (`rb_<name>/4` per method, `rs_<name>/4` per class method)
    * top-level code  -> `Main.run/0`, top-level defs -> functions in Main
    * rebinding       -> SSA: branches/loops return tuples of the locals they rebind
    * while loops     -> tail-recursive closures carrying the rebound locals
    * blocks          -> `fn args_list -> ... end`
    * known types     -> raw BEAM arithmetic; unknown -> inline integer fast path + generic dispatch

  Classes are closed, so the whole hierarchy is known at compile time: inherited
  methods become delegating functions and `super` is a static call.
  Values are exactly the interpreter's, and the slow path reuses its core library.
  """
  alias RuBEAM.{Env, Klass, Locals, Obj, Values}
  alias RuBEAM.Compiler.Types
  alias RuBEAM.Compiler.Namespaces
  alias RuBEAM.Runtime, as: RT

  @adds RuBEAM.Mutation.adds()

  defmodule Unsupported do
    defexception [:message, :line]
  end

  defmodule Ctx do
    @moduledoc false
    defstruct main: nil,
              classes: %{},
              top: %{},
              rets: %{},
              user_names: MapSet.new(),
              # class methods' names and attr_writers' (with user_names: every
              # name a compiled method answers)
              other_names: MapSet.new(),
              # methods added to builtin classes (`class String; def squish`):
              # call sites with these names skip the builtin fast paths
              ext_names: MapSet.new(),
              # names private or protected in some class (hidden_names)
              hidden: %{},
              # in a library's class, of a quick compile: the program's own classes, which
              # its code doesn't list (listed/2). nil: code lists every class
              own: nil,
              # {class, "@@x"} => :body or :method, where the class sets it (cvar_class/3)
              cvars: %{},
              module: nil,
              class: nil,
              kind: :main,
              init?: false,
              method: nil,
              ret_tag: nil, ret_self: false, ret_init: false,
              # a method that never asks for the last match (`$~`, `$1`…)
              quiet: false,
              vars: MapSet.new(),
              captured: MapSet.new(),
              types: %{},
              loop: nil,
              block_tag: nil,
              in_block: false,
              # compiling an instance_eval/exec form of a block (self_block_fun):
              # `next v` ends it with v
              self_block: false,
              # compiling the ordinary-block form of a loop (c_iter's fallback):
              # the loops in it are blocks too, or each level would double the code
              noloop: false,
              box: nil,
              self_boxed: false,
              # the enclosing block's box {ref, names}: break/next store it first
              block_box: nil, block_yb: nil,
              # {self, inout variables} of the method around a block with another self, for its `return`
              ret_outer: nil,
              # enclosing begin/rescue bodies [{slot_var, names, self?}]: their
              # writes are saved so the rescue clause sees them (see c_begin)
              rbox: [],
              rev: MapSet.new(),
              vecs: MapSet.new(),
              vec_sets: %{},
              vec_entry: %{},
              lex: [],
              consts: MapSet.new(),
              const_lits: %{},
              # constants that are another name of a class: name => the class's (const_classes)
              const_classes: %{},
              # Swift-style mutation (see RuBEAM.Mutation)
              mut: %{},
              # instance variables' classes and what the methods they reach change
              # (Compiler.IvarTypes, Mutation.analyze_typed): %{ivars, effects}
              ityping: nil,
    # the def being compiled, {line, name}: its RBS comment's parameter types
    def_key: nil,
              mut?: false,
              mconv: nil
  end

  @kernel ~w(puts print p pp raise fail spawn system loop sleep rand format sprintf gets exit at_exit Integer Float String Array warn
             require require_relative load gem open)
  @mutators ~w(__extend compare_by_identity instance_variable_set remove_instance_variable << push append unshift prepend concat []= pop shift delete delete_at clear store update replace insert fill setbyte delete_if keep_if instance_eval instance_exec set_backtrace send public_send __send__)
  @not_setters ~w(== != <= >= === =~ !)
  # Kernel methods: bare calls to these never resolve to a user method
  @kernel_names ~w(gem __rubeam_undef __rubeam_undef? __rubeam_ca puts p pp print warn raise fail require require_relative load lambda proc loop format sprintf printf
                   sleep rand srand Integer Float String Array Hash Rational catch throw block_given? exit abort at_exit
                   spawn system gets freeze frozen? send public_send __send__ respond_to? is_a? kind_of? instance_of? tap then
                   itself object_id class dup clone inspect to_s hash nil? __method__ __native__ binding caller
                   instance_variable_get instance_variable_set instance_variables method methods attr_accessor
                   attr_reader attr_writer private public protected include extend define_method instance_eval
                   instance_exec yield_self __rubeam_tap with ==)
  @int_ops %{"+" => :+, "-" => :-, "*" => :*, ">>" => :bsr, "<<" => :bsl, "&" => :band, "|" => :bor, "^" => :bxor}
  # methods that need the full dispatcher (kernel-level / reflective)
  @no_direct Map.new(~w(send public_send __send__ respond_to? method instance_variable_get is_a? kind_of? instance_of? class), &{&1, true})
  @cmp_ops %{"<" => :<, ">" => :>, "<=" => :"=<", ">=" => :>=, "==" => :==, "!=" => :"/="}
  @exc_builtins ~w(Exception StandardError RuntimeError ArgumentError TypeError NameError NoMethodError
                   ZeroDivisionError KeyError IndexError LocalJumpError NotImplementedError FrozenError ImmutableError)

  # ===================================================================
  # Entry
  # ===================================================================

  @doc "Returns `{main_module, quoted, diagnostics}`. Raises Unsupported for constructs it can't compile yet."
  def compile!(ast, file \\ "nofile", main \\ nil, keep? \\ false) do
    main = main || Module.concat([RuBEAM.Prog, "P#{System.unique_integer([:positive])}"])
    stmts = RuBEAM.Timing.phase("namespaces", fn -> Namespaces.flatten(body_list(ast["statements"])) |> self_mutators() |> RuBEAM.Compiler.SharedObjects.run() end)
    {classes, top} = collect(stmts, main)

    # attribute readers compiled from the schema cache (RuBEAM.SchemaReaders):
    # the program again, with each model reopened to add them
    {stmts, classes, top} =
      case schema_readers(file, stmts, classes) do
        nil ->
          {stmts, classes, top}

        src ->
          stmts = Namespaces.flatten(body_list(ast["statements"]) ++ body_list(RuBEAM.Parser.parse_string!(src, "(schema cache)")["statements"])) |> self_mutators() |> RuBEAM.Compiler.SharedObjects.run()
          {classes, top} = collect(stmts, main)
          {stmts, classes, top}
      end
    RuBEAM.Mutation.put_defined(defined_names(classes, top), reader_names(classes))
    stmts = self_bangs(stmts)
    {classes, top} = collect(stmts, main)
    ivars = RuBEAM.Timing.phase("ivar types", fn -> RuBEAM.Compiler.IvarTypes.infer(stmts, classes, file) end)
    typing = %{ivars: ivars, resolve: ivar_resolver(classes), holders: plain_holders(classes)}
    {mut, effects} = RuBEAM.Timing.phase("mutation analysis", fn -> RuBEAM.Mutation.analyze_typed(stmts, typing) end)
    RuBEAM.Mutation.put(mut)
    if System.get_env("RUBEAM_DEBUG_MUT"), do: IO.inspect(Map.take(mut, String.split(System.get_env("RUBEAM_DEBUG_MUT"), ",")), label: "mut")
    if f = System.get_env("RUBEAM_DUMP_MUT"), do: File.write!(f, :erlang.term_to_binary(mut))
    check_sealed(classes)

    rets =
      for {name, d} <- top, sig = Types.parse_sig(d["signature"]), into: %{}, do: {name, elem(sig, 1)}

    ctx = %Ctx{
      main: main,
      classes: RuBEAM.Compiler.Constructors.run(classes),
      top: top,
      rets: rets,
      user_names: user_names(classes),
      other_names: other_names(classes),
      ext_names: ext_names(classes),
      hidden: hidden_names(classes),
      mut: mut,
      ityping: %{ivars: ivars, effects: effects},
      consts: MapSet.new(written_consts(stmts)),
      const_lits: const_lits(stmts),
      const_classes: const_classes(stmts),
      cvars: cvar_sets(stmts, :body, %{})
    }

    main_stmts = Enum.reject(stmts, &(&1["type"] in ["def_node", "class_node"]))
    analysis = RuBEAM.Timing.phase("array analysis", fn -> vec_analysis(ctx, main_stmts) end)

    ctx = %{
      ctx
      | vec_sets: Map.new(analysis, fn {k, {all, _}} -> {k, all} end),
        vec_entry: Map.new(analysis, fn {k, {_, entry}} -> {k, entry} end)
    }

    env = %Env{program: program(classes, top, main, stmts), self: %Obj{class: "Object"}}

    # kept for methods compiled while the program boots (RuBEAM.Eval: a
    # class_eval/module_eval of source text)
    :persistent_term.put({:rubeam_ctx, main}, ctx)
    # each class's module, own methods and superclass, which every method defined at run
    # time is checked against (Runtime.check_override!): apart from the context,
    # as a cached program's boot needs these and mostly not that
    :persistent_term.put({:rubeam_own_methods, main}, Map.new(classes, fn {c, i} -> {c, {i.mod, Map.new(i.methods, fn {m, _} -> {m, true} end), i.sup}} end))

    # memoizing readers (`def errors = @errors ||= Errors.new(self)`), for
    # writing a mutation back through `record.errors.add(...)`
    :persistent_term.put({:rubeam_memo_readers, main}, Map.merge(memo_readers(classes), held_readers(classes)))

    holder_mode(ctx)

    {res, diags} =
      Code.with_diagnostics(fn ->
        try do
          {:ok, RuBEAM.Timing.phase("codegen + elixir compile", fn -> compile_modules(stmts, ctx, env, file, keep?) end)}
        rescue
          e in Unsupported -> reraise e, __STACKTRACE__
          e ->
            # (where in the compiler it was)
            if System.get_env("RUBEAM_DEBUG"), do: IO.puts(:stderr, Exception.format_stacktrace(__STACKTRACE__))
            {:error, e}
        end
      end)

    with {:error, e} <- res do
      errs = for d <- diags, d.severity == :error, do: "  line #{inspect(d.position)}: #{d.message}"
      raise CompileError, description: "internal compiler error: #{Exception.message(e)}\n" <> Enum.join(errs, "\n")
    end

    {main, elem(res, 1), diags}
  after
    Process.get_keys() |> Enum.filter(&match?({:rubeam_flag, _}, &1)) |> Enum.each(&Process.delete/1)
  end

  @doc """
  Compiles `defs` (def nodes of a runtime `module_eval`) as the module `mod`,
  against the program's compile context. `owner` is the compiled class the
  methods belong to, or nil (an anonymous module: self calls dispatch at run
  time). Returns the quoted module.
  """
  def compile_fragment(ctx, owner, mod, defs), do: RuBEAM.Fresh.scoped(mod, fn -> fragment(ctx, owner, mod, defs) end)

  defp fragment(ctx, owner, mod, defs) do
    holder_mode(ctx)
    info = owner && ctx.classes[owner]
    ctx = %{ctx | class: info && info.name, module: mod, lex: (info && info.lex) || [], kind: :instance}
    ctx = if info && info.module? && Enum.any?(ctx.classes, fn {_, c} -> owner in c.extends end), do: Map.put(ctx, :extends_class, true), else: ctx

    funs =
      Enum.flat_map(defs, fn d ->
        {fun, ctx} = if d["receiver"], do: {sname(d["name"]), %{ctx | kind: :class}}, else: {fname(d["name"]), ctx}

        d =
          if info,
            do: d,
            else: %{d | "body" => to_self_calls(d["body"], MapSet.new(unresolved_calls(d["body"], ctx)))}

        method_defs(d, fun, ctx)
      end)

    # (Method#parameters: a compiled class's are in the program's table)
    entry = &String.to_atom(if(&1["receiver"], do: "rs_", else: "rb_") <> &1["name"])
    params = Map.new(defs, &{entry.(&1), param_list(&1)})
    # (which arguments each gives back: RT.late_mcall)
    inout = for d <- defs, m = ctx.mut[d["name"]], m.inout != [], into: %{}, do: {entry.(d), m.inout}

    quoted =
      quote do
        defmodule unquote(mod) do
          @moduledoc false
          unquote(env_ref(ctx.main))
          unquote_splicing(funs)
          def __rb_params, do: unquote(Macro.escape(params))
          def __rb_inout, do: unquote(Macro.escape(inout))
        end
      end

    Macro.prewalk(quoted, fn
      {name, meta, c} when is_atom(name) and is_atom(c) and c != nil -> {name, meta, nil}
      other -> RuBEAM.Fresh.tag_atom(other)
    end)
  after
    Process.get_keys() |> Enum.filter(&match?({:rubeam_flag, _}, &1)) |> Enum.each(&Process.delete/1)
  end

  # Generated modules only call each other at run time, so they compile
  # independently: in parallel, without signature inference (nothing type
  # checks against them), debug info or docs.
  #
  # A class's code depends on the program (ctx), not on other classes' code, so
  # it's generated in parallel too, and compiled by the process that made it:
  # what the program is made of is read from persistent_term, not copied to
  # each. Returns the quoted modules when asked for (keep?), or nil.
  # (module_definition: compiled, each class's definition is a module of its
  # own, compiled, loaded and run to define the class)
  @compiler_options [infer_signatures: false, debug_info: false, docs: false, no_warn_undefined: :all, ignore_module_conflict: true, module_definition: :interpreted]

  @load_later 4000

  defp compile_modules(stmts, ctx, env, file, keep?) do
    opts = Code.compiler_options()
    {:min_heap_size, heap} = :erlang.system_info(:min_heap_size)
    # no_warn_undefined: siblings compiled in parallel aren't loaded yet, and
    # each "undefined module" warning scans the whole code path for a hint
    # ignore_module_conflict: or each new module is first searched for on disk
    Code.compiler_options(@compiler_options)

    dump = System.get_env("RUBEAM_DUMP_QUOTED")
    # the last compile's classes, by their code's hash (nil: not cached)
    last = Process.delete(:rubeam_last_units)
    # (a compile that failed may have left some)
    Process.delete(:rubeam_units)
    key = {:rubeam_codegen, ctx.main}
    top = top_level(stmts, ctx)
    # (an error handler isn't loaded by being called)
    Code.ensure_loaded!(RuBEAM.Compiler.NoMacros)
    answers = :ets.new(:rubeam_answers, [:public, read_concurrency: true, write_concurrency: true])
    :persistent_term.put(key, %{own: if(quick?(), do: own_classes(stmts)), stmts: stmts, ctx: ctx, env: env, last: last, used: if(last && !quick?(), do: RuBEAM.Cold.used(ctx.main, own_classes(stmts))), top: top, dict: [{:rubeam_answers, answers} | Process.get()]})

    # Biggest first: the parallel compile is over when the last module is,
    # and the classes differ a lot in size, so a big one found late leaves the
    # other cores idle
    views = with(%{} = c <- ctx.classes["ActionView::Base"], n when n != nil <- view_modules(c), do: Enum.map(0..(n - 1), &{:views, &1}), else: (_ -> []))
    items = [:main | top.items] ++ views ++ (ctx.classes |> Enum.sort_by(fn {_, c} -> :erts_debug.flat_size({c.methods, c.smethods}) * -1 end) |> Enum.map(&elem(&1, 0)))

    try do
      # (first: the others' calls to it are checked against it)
      Process.put(:rubeam_beams, compile_env(ctx, env) ++ Process.get(:rubeam_beams, []))

      quoted =
        items
        |> Enum.with_index()
        |> Task.async_stream(
          fn {item, i} ->
            :erlang.system_flag(:min_heap_size, compile_heap(i, length(items)))
            p = seen_by(item, :persistent_term.get(key))
            for {k, v} <- p.dict, k not in [:"$ancestors", :"$initial_call", :"$callers"], do: Process.put(k, v)
            # (and the process Elixir compiles the class in has it from this one)
            Process.flag(:error_handler, RuBEAM.Compiler.NoMacros)

            {res, diags} =
              Code.with_diagnostics(fn ->
                try do
                  {gen, m} = :timer.tc(fn -> generate(item, p) end)
                  # not loaded yet, which happens one module at a time
                  :erlang.put(:elixir_compiler_dest, {"", false})
                  # (what's missing is known by now: nothing will be run)
                  {us, {unit, beams}} = :timer.tc(fn -> if collect?(), do: {nil, []}, else: compile_unit(m, file, p) end)
                  if System.get_env("RUBEAM_TIME_MODS") && gen + us > 500_000,
                    do: IO.puts(:stderr, "[time]   #{if is_binary(item), do: item, else: inspect(item)}: #{Float.round(gen / 1_000_000, 2)}s + #{Float.round(us / 1_000_000, 2)}s#{if us > 5_000_000, do: biggest(m)}")
                  {:beams, unit, beams, if(keep? or dump != nil, do: m)}
                rescue
                  e -> {:error, e, __STACKTRACE__}
                end
              end)

            {res, diags}
          end,
          timeout: :infinity,
          # (in order: of several errors, always the same one is reported)
          ordered: true,
          max_concurrency: System.schedulers_online()
        )
        |> Enum.map(fn
          # kept for RuBEAM.Cache
          {:ok, {{:beams, unit, beams, m}, _}} ->
            if unit, do: Process.put(:rubeam_units, [{unit, Enum.map(beams, &elem(&1, 0))} | Process.get(:rubeam_units, [])])
            Process.put(:rubeam_beams, beams ++ Process.get(:rubeam_beams, []))
            m

          {:ok, {{:error, e, st}, diags}} ->
            for d <- diags, d.severity == :error, do: IO.puts(:stderr, "  line #{inspect(d.position)}: #{d.message}")
            reraise e, st
        end)

      if last,
        do: RuBEAM.Timing.note(fn -> "#{Enum.count(Process.get(:rubeam_units, []), fn {u, _} -> is_map_key(last, u) end)} of #{length(items)} modules as they were, #{:ets.lookup_element(answers, :shared, 2, 0)} library classes compiled before" end)

      [_env | beams] = Enum.reverse(Process.get(:rubeam_beams))
      # (a big program that's going to the cache is loaded from there, each class when it's first
      # called: all of a 9,500-class one's functions are more than the VM's table holds, 524,288)
      if length(items) > @load_later and Process.get(:rubeam_storing),
        do: Process.put(:rubeam_unloaded, true),
        else: RuBEAM.Timing.phase("load compiled", fn -> RuBEAM.Cache.load_beams(beams) end)

      if dump, do: File.write!(dump, :erlang.term_to_binary(quoted))
      if keep?, do: {:__block__, [], quoted}
    after
      :erlang.system_flag(:min_heap_size, heap)
      :persistent_term.erase(key)
      :ets.delete(answers)
      Code.compiler_options(Map.take(opts, [:infer_signatures, :debug_info, :docs, :no_warn_undefined, :ignore_module_conflict, :module_definition]) |> Map.to_list())
    end
  end

  # The names of a class's methods that the program's own files define, also in a class of
  # Rails: a helper, a method added to String
  defp own_methods({:defmodule, _, [mod | _]}, ctx) do
    with {_, c} <- Enum.find(ctx.classes, fn {_, c} -> c.mod == mod end) do
      # (a shim's line has no file, nor has the main file's: what shims define in the class is taken for theirs)
      shim? = MapSet.member?(Process.get(:rubeam_shim_classes, MapSet.new()), c.name)
      shims = Process.get(:rubeam_shim_methods, MapSet.new())
      lines = Enum.concat([for({n, d} <- c.methods, do: {n, d["line"]}), for({n, d} <- c.smethods, do: {"." <> n, d["line"]}), Map.get(c, :attr_lines, %{})])

      for {n, l} <- lines, is_integer(l), not RuBEAM.Loader.library_line?(l),
          not (shim? and MapSet.member?(shims, {c.name, n}) and match?({nil, _}, RuBEAM.Loader.decode_line(l))),
          into: MapSet.new(),
          do: n
    else
      _ -> MapSet.new()
    end
  end

  # The classes only the program's own files define: neither a gem's or Ruby's nor a shim's
  defp own_classes(stmts) do
    shims = Process.get(:rubeam_shim_classes, MapSet.new())

    stmts
    |> Enum.filter(&(&1["type"] == "class_node"))
    |> Enum.group_by(& &1["name"], &(RuBEAM.Loader.library_line?(&1["line"]) or &1["line"] == nil))
    |> Enum.flat_map(fn {c, library} -> if Enum.any?(library) or Values.builtin?(c) or MapSet.member?(shims, c), do: [], else: [c] end)
    |> MapSet.new()
  end

  # The heap, in words, a process starts with while the i-th biggest class is
  # compiled. Elixir compiles each in a process it spawns, and growing from
  # nothing to hundreds of MB, collecting on the way, was a third of the time.
  # (It's a setting of the whole VM, so it may be a neighbour's: they're
  # compiled in order of size. Small programs are left alone.)
  defp compile_heap(_, n) when n < 200, do: 233
  defp compile_heap(i, _) when i < 4, do: 16_000_000
  defp compile_heap(i, _) when i < 100, do: 4_000_000
  defp compile_heap(_, _), do: 2_000_000

  # Compiles a module, unless the program's last compile had one of the very same
  # code: most of an edited program is as it was, and most of any program when
  # it's RuBEAM that changed. See RuBEAM.Cache.unit for what else a module
  # depends on. -> {its code's hash, beams}
  # (RUBEAM_TIME_MODS: of a slow module, its biggest functions, in words, and where each starts)
  defp biggest(m) do
    {_, defs} = Macro.prewalk(m, [], fn {d, _, [{name, _, _} | _]} = q, acc when d in [:def, :defp] -> {nil, [{:erts_debug.flat_size(q), name, first_line(q)} | acc]}; q, acc -> {q, acc} end)
    defs |> Enum.sort(:desc) |> Enum.take(4) |> Enum.map_join(fn {n, name, at} -> "\n[time]       #{Macro.to_string(name)} #{n} #{at}" end)
  end

  defp first_line(q) do
    {_, l} = Macro.prewalk(q, nil, fn {{:., _, [_, :put]}, _, [:rubeam_line, l]} = x, nil when is_integer(l) -> {x, l}; x, acc -> {x, acc} end)
    l && RuBEAM.Loader.location("line", l)
  end

  defp compile_unit(m, file, %{last: nil}), do: {nil, compile_one(RuBEAM.Parser.own_strings(m), file)}

  # (a library's class, in a quick compile: whichever program compiled it)
  defp compile_unit(m, _file, %{last: last, ctx: %{own: own}}) when own != nil do
    unit = RuBEAM.Cache.unit(m, "(library)", @compiler_options)

    case RuBEAM.Cache.unit_beams(last, unit) || RuBEAM.Cache.shared(unit) do
      nil ->
        beams = compile_one(RuBEAM.Parser.own_strings(m), "(library)")
        RuBEAM.Cache.share(unit, beams)
        {unit, beams}

      beams ->
        :ets.update_counter(:erlang.get(:rubeam_answers), :shared, 1, {:shared, 0})
        {unit, beams}
    end
  end

  defp compile_unit(m, file, %{last: last, used: used} = p) do
    slim = RuBEAM.Cold.slim(m, used, own_methods(m, p.ctx))
    unit = RuBEAM.Cache.unit(if(slim, do: [m, slim], else: m), file, @compiler_options)

    # (generating the code cut strings up again)
    {unit,
     RuBEAM.Cache.unit_beams(last, unit) ||
       compile_one(RuBEAM.Parser.own_strings(m), file) ++
         if(slim, do: for({mod, beam} <- compile_one(RuBEAM.Parser.own_strings(slim), file), do: {{:slim, mod}, beam}), else: [])}
  end

  @doc false
  # Code.compile_quoted without Elixir's type checker around it: that looks up
  # every module a module calls, on disk when it isn't compiled yet, one at a
  # time through the code server, to warn about code nobody wrote
  def compile_one(m, file), do: :elixir_compiler.quoted(m, file, fn _, _ -> :ok end)

  # the program as the code of one of its classes sees it (Ctx.own)
  defp seen_by(item, %{own: own} = p) when own != nil and is_binary(item),
    do: if(MapSet.member?(own, item), do: p, else: put_in(p.ctx.own, own))

  defp seen_by(_, p), do: p

  defp generate(item, p), do: RuBEAM.Fresh.scoped(item, fn -> generate_module(item, p) end)

  # RUBEAM_QUICK_COMPILE=1: without the passes of the Erlang compiler that only make
  # code faster. For tests, which ask what a program does: compiling Rails takes
  # half the CPU time.
  @quick [:no_copt, :no_ssa_opt, :no_bool_opt, :no_type_opt, :no_bsm_opt, :no_share_opt, :no_throw_opt, :no_recv_opt, :no_postopt]
  @doc false
  def quick?, do: System.get_env("RUBEAM_QUICK_COMPILE") not in [nil, "", "0"]

  defp generate_module({:views, n}, %{ctx: ctx}) do
    {:defmodule, meta, [al, [do: body]]} = views_module(n, ctx.classes["ActionView::Base"], ctx)
    if(quick?(), do: {:defmodule, meta, [al, [do: {:__block__, [], [quote(do: @compile(unquote(@quick))), body]}]]}, else: {:defmodule, meta, [al, [do: body]]}) |> plain_vars()
  end

  defp generate_module(item, %{ctx: ctx, env: env, top: top}) do
    quoted =
      if item == :main or match?({:top, _}, item) or quick?() do
        # it holds top-level code that runs once: the Erlang type optimizer is
        # most of its compile time and buys nothing there, nor does moving
        # reads nearer their use, which takes a minute over a big function
        # (ruby/spec's files, all blocks at the top level), nor alias analysis, which
        # took over 5 minutes on ActiveStorage's
        {:defmodule, meta, [al, [do: body]]} =
          case item do
            :main -> main_module(top, ctx)
            {:top, _} -> top_module(item, top, ctx)
            _ -> class_module(Map.fetch!(ctx.classes, item), ctx, env)
          end

        off = if(quick?(), do: @quick, else: [:no_type_opt, :no_ssa_opt_sink, :no_ssa_opt_alias])
        {:defmodule, meta, [al, [do: {:__block__, [], [quote(do: @compile(unquote(off))), body]}]]}
      else
        class_module(Map.fetch!(ctx.classes, item), ctx, env)
      end

    plain_vars(quoted)
  end

  # Generated code is unhygienic by design: rb_self/rb_blk/locals are shared between
  # quote fragments and Macro.var, so drop the quote context from every variable.
  defp plain_vars(quoted) do
    Macro.prewalk(quoted, fn
      {name, meta, c} when is_atom(name) and is_atom(c) and c != nil -> {name, meta, nil}
      {:__rb_tag__, _, _} = tag -> RuBEAM.Fresh.tag_atom(tag)
      other -> pd_call(other)
    end)
  end

  @doc """
  `Process.get/put/delete` in generated code, written as the VM's own calls
  with Elixir's answers (nil for no value), as RuBEAM.PD does for the
  runtime: Elixir's are functions calling one another first.
  """
  def pd_inline(quoted), do: Macro.prewalk(quoted, &pd_call/1)

  defp pd_call({{:., _, [p, f]}, _, [_ | _] = args} = call) when f in [:get, :put, :delete] do
    if p == Process or match?({:__aliases__, _, [:Process]}, p), do: pd_expand(f, args), else: call
  end

  defp pd_call(other), do: other

  defp pd_expand(f, args) do
    {erl, args, default} =
      case {f, args} do
        {:get, [k]} -> {:get, [k], nil}
        {:get, [k, d]} -> {:get, [k], d}
        {:put, [k, v]} -> {:put, [k, v], nil}
        {:delete, [k]} -> {:erase, [k], nil}
      end

    v = {:pd__v, [], nil}
    {:case, [], [{{:., [], [:erlang, erl]}, [], args}, [do: [{:->, [], [[:undefined], default]}, {:->, [], [[v], v]}]]]}
  end

  # self.name(...) through self's class module. In a reopened builtin
  # (Hash, String…) self is usually a raw value, whose method is the
  # builtin's own; a subclass instance (an Obj) still dispatches virtually.
  # A call on self of a method its class has: directly, or by self's class where
  # subclasses have their own. (Through `mod` it costs an export-table lookup and a
  # list of the arguments: 22 ns, and 5 directly.)
  defp self_static(%{own: own} = ctx, name, aq, kw, bq) when own != nil do
    # (two are enough to know that it isn't one)
    whose =
      once_a_program({:whose, name, ctx.class}, fn ->
        owners = method_owners(ctx, name)
        Enum.take(for(c <- subclasses(ctx, ctx.class), o = owners[c], uniq: true, do: o), 2)
      end)

    cond do
      Values.builtin?(ctx.class) ->
        self_dispatch(ctx, name, [self_var(), aq, kw, bq])

      # (whether a class of the program has its own is asked of all of them)
      match?([_], whose) ->
        [{kind, o}] = whose
        owner = ctx.classes[o]
        if kind == :method, do: target_call(owner.mod, fname(name), owner.methods[name], [self_var(), aq, kw, bq]), else: dyn_call(owner.mod, fname(name), [self_var(), aq, kw, bq])

      true ->
        {pre, aq, kw, bq} = once(aq, kw, bq)
        args = [self_var(), aq, kw, bq]
        rest = quote(do: (_ -> unquote(self_dispatch(ctx, name, args))))
        block(pre ++ [{:case, [], [self_var(), [do: (static_clauses(ctx, name, {:below, ctx.class}, args) || []) ++ rest]]}])
    end
  end

  defp self_static(ctx, name, aq, kw, bq) do
    among = {:below, ctx.class}

    # (in a reopened core class self may be a bare value, `{}`, which no class's clause matches)
    case if(not Values.builtin?(ctx.class), do: static_clauses(ctx, name, among, [self_var(), aq, kw, bq])) do
      [{:->, _, [_, call]}] ->
        call

      nil ->
        self_dispatch(ctx, name, [self_var(), aq, kw, bq])

      _ ->
        {pre, aq, kw, bq} = once(aq, kw, bq)
        block(pre ++ [{:case, [], [self_var(), [do: static_clauses(ctx, name, among, [self_var(), aq, kw, bq])]]}])
    end
  end

  defp self_dispatch(ctx, name, args) do
    if Values.builtin?(ctx.class) do
      {_, owner} = find_method(ctx, ctx.class, name)
      [recv, aq, kw, bq] = args
      {pre, aq, kw, bq} = once(aq, kw, bq)
      args = [recv, aq, kw, bq]

      block(pre ++ [quote do
        case rb_self do
          %RuBEAM.Obj{mod: mm} when mm != nil -> unquote(dyn_call(quote(do: mm), fname(name), args))
          _ -> unquote(dyn_call(owner.mod, fname(name), args))
        end
      end])
    else
      dyn_call(quote(do: :erlang.map_get(:mod, rb_self)), fname(name), args)
    end
  end

  defp caused_raises(%{"type" => "call_node", "receiver" => nil, "name" => n, "block" => nil} = c, exc) when n in ["raise", "fail"] do
    args = (c["arguments"] && c["arguments"]["arguments"]) || []
    q = %{"type" => "__q__", "q" => exc}
    %{c | "name" => "__raise_caused", "arguments" => %{"type" => "arguments_node", "arguments" => [q | caused_raises(args, exc)], "line" => c["line"]}}
  end

  defp caused_raises(%{"type" => t} = n, _exc) when t in ["def_node", "class_node", "module_node", "lambda_node"], do: n
  defp caused_raises(%{} = m, exc), do: Map.new(m, fn {k, v} -> {k, caused_raises(v, exc)} end)
  defp caused_raises(l, exc) when is_list(l), do: Enum.map(l, &caused_raises(&1, exc))
  defp caused_raises(x, _exc), do: x

  # does a block body mutate one of its parameters (`c.x = 1`, `c << x`,
  # `c[k] = v`, a mutating method)? Nested blocks count too.
  defp mutates_params?(stmts, params, ctx) do
    ps = MapSet.new(params)

    # `build(x)`, and build changes its argument (not a call compiled as a read:
    # `@set.include?(s)` on a typed ivar changes nothing)
    passed = fn c ->
      not typed_read?(c, ctx) and Enum.any?((ctx.mut[c["name"]] || %{inout: []}).inout, fn i ->
        a = RuBEAM.Mutation.arg_at(c, i)
        is_map(a) and a["type"] == "local_variable_read_node" and MapSet.member?(ps, a["name"])
      end)
    end

    walk = fn walk, node ->
      case node do
        %{"type" => "call_node", "name" => m, "receiver" => r} = c when r != nil ->
          root = param_root(r)

          hit =
            root != nil and MapSet.member?(ps, root) and
              ((String.ends_with?(m, "=") and m not in ["==", "!=", "<=", ">=", "==="]) or
                 RuBEAM.Mutation.mutator?(m) or Map.has_key?(ctx.mut, m))

          hit or passed.(c) or Enum.any?(Map.values(c), &walk.(walk, &1))

        %{"type" => "call_node"} = c ->
          passed.(c) or Enum.any?(Map.values(c), &walk.(walk, &1))

        %{"type" => t, "receiver" => r} when t in ["index_or_write_node", "index_and_write_node", "index_operator_write_node",
                                                    "call_or_write_node", "call_and_write_node", "call_operator_write_node"] ->
          (param_root(r) != nil and MapSet.member?(ps, param_root(r))) or Enum.any?(Map.values(node), &walk.(walk, &1))

        %{} = m -> Enum.any?(Map.values(m), &walk.(walk, &1))
        l when is_list(l) -> Enum.any?(l, &walk.(walk, &1))
        _ -> false
      end
    end

    walk.(walk, stmts)
  end

  defp param_root(%{"type" => "local_variable_read_node", "name" => n}), do: n
  defp param_root(%{"type" => "call_node", "receiver" => r}) when r != nil, do: param_root(r)
  defp param_root(_), do: nil

  defp body_list(nil), do: []
  defp body_list(%{"type" => "statements_node", "body" => b}), do: b
  defp body_list(other), do: [other]

  # RUBEAM_DEBUG_MISSING=1: everything that can't be loaded or compiled is
  # listed in one run, and left out, to see what a program needs
  def collect? do
    case Process.get(:rubeam_collect) do
      nil -> tap(System.get_env("RUBEAM_DEBUG_MISSING") != nil, &Process.put(:rubeam_collect, &1))
      v -> v
    end
  end

  def report(%Unsupported{} = e), do: IO.puts(:stderr, "[unsupported] " <> RuBEAM.Loader.locate_lines(e.message))

  defp node_or_report(t, n, ctx) do
    node(t, n, ctx)
  rescue
    e in Unsupported -> report(e); {nil, ctx}
  end

  defp unsupported(node, what),
    do: raise(Unsupported, message: "#{what} (line #{node["line"]})", line: node["line"])

  # a class/module body's constant: its value is computed with self = the
  # class (`X = @list` reads the module's @list, `BASE = new`)
  defp const_init(val, [owner | _] = lex, ctx) when is_map_key(ctx.classes, owner) do
    {q, _} = c(val, %{ctx | lex: lex, kind: :class, class: owner, module: ctx.classes[owner].mod, method: nil})
    quote(do: (fn rb_self -> _ = rb_self; unquote(q) end).({:class, unquote(owner)}))
  end

  defp const_init(val, lex, ctx) do
    {q, _} = c(val, %{ctx | lex: lex || ctx.lex})
    q
  end

  # ===================================================================
  # Program structure
  # ===================================================================

  # In a reopened builtin (`class Hash; def except!(*ks) = ks.each { |k| delete(k) }`)
  # a bare builtin mutator acts on self: made explicit (`self.delete(k)`) so the
  # call rebinds self, also from inside loop bodies. So in a class that extends
  # one (`class FieldList < Array`: `insert i, field`)
  defp self_mutators(stmts) do
    tops = for %{"type" => "def_node", "receiver" => nil, "name" => m} <- stmts, into: MapSet.new(), do: m

    own =
      for %{"type" => "class_node", "name" => c} = n <- stmts, Values.builtin?(c), reduce: %{} do
        acc -> Map.update(acc, c, def_names(n), &MapSet.union(&1, def_names(n)))
      end

    # (with what its superclasses define; in order, as a class is after its superclass)
    extending =
      Enum.reduce(stmts, %{}, fn
        %{"type" => "class_node", "name" => c} = n, acc when not is_map_key(own, c) ->
          sup = n["superclass"] && Namespaces.path_name(n["superclass"])
          sup = sup && String.trim_leading(sup, "::")

          case acc do
            %{^c => names} -> Map.put(acc, c, MapSet.union(names, def_names(n)))
            _ when sup in ["Array", "Hash", "String"] -> Map.put(acc, c, def_names(n))
            %{^sup => names} -> Map.put(acc, c, MapSet.union(names, def_names(n)))
            _ -> acc
          end

        _, acc ->
          acc
      end)

    own = Map.merge(own, extending)

    Enum.map(stmts, fn
      %{"type" => "class_node", "name" => c} = n when is_map_key(own, c) ->
        skip = MapSet.union(own[c], tops)
        update_in(n, ["body"], &self_recv(&1, skip))

      st ->
        st
    end)
  end

  # A bare `title_will_change!` no source defines (ActiveModel makes it at run
  # time) may change self: written `self.title_will_change!`, whose call stores
  # self back. Not in a block, which may run with another self.
  defp self_bangs(list) when is_list(list), do: Enum.map(list, &self_bangs/1)
  defp self_bangs(%{"type" => "class_node", "body" => %{"body" => b} = body} = n), do: %{n | "body" => %{body | "body" => self_bangs(b)}}
  defp self_bangs(%{"type" => "def_node", "receiver" => nil} = d), do: %{d | "body" => bangs(d["body"])}
  defp self_bangs(n), do: n

  defp bangs(%{"type" => t} = n) when t in ["block_node", "lambda_node", "def_node", "class_node", "module_node", "singleton_class_node"], do: n

  defp bangs(%{"type" => "call_node", "receiver" => nil, "name" => m} = n) do
    n = Map.new(n, fn {k, v} -> {k, bangs(v)} end)

    # (and an exception's own `set_backtrace(cause.backtrace)`)
    if m == "set_backtrace" or (m != "exit!" and RuBEAM.Mutation.undefined_bang?(m)),
      do: Map.put(n, "receiver", %{"type" => "self_node", "line" => n["line"]}),
      else: n
  end

  defp bangs(%{} = n), do: Map.new(n, fn {k, v} -> {k, bangs(v)} end)
  defp bangs(l) when is_list(l), do: Enum.map(l, &bangs/1)
  defp bangs(x), do: x

  defp def_names(n), do: for(%{"type" => "def_node", "receiver" => nil, "name" => m} <- body_list(n["body"]), into: MapSet.new(), do: m)

  defp self_recv(%{"type" => t} = n, _skip) when t in ["class_node", "module_node", "lambda_node"], do: n

  defp self_recv(%{"type" => "call_node", "receiver" => nil, "name" => m} = n, skip) do
    n = Map.new(n, fn {k, v} -> {k, self_recv(v, skip)} end)

    if mutator?(m) and m not in ["instance_eval", "instance_exec"] and not MapSet.member?(skip, m),
       do: Map.put(n, "receiver", %{"type" => "self_node", "line" => n["line"]}),
       else: n
  end

  defp self_recv(%{"type" => _} = n, skip), do: Map.new(n, fn {k, v} -> {k, self_recv(v, skip)} end)
  defp self_recv(list, skip) when is_list(list), do: Enum.map(list, &self_recv(&1, skip))
  defp self_recv(other, _skip), do: other

  @doc false
  def defined_names(classes, top),
    do: Map.keys(top) ++ Enum.flat_map(classes, fn {_, c} -> Map.keys(c.methods) ++ Map.keys(c.smethods) end)

  @doc "names, of core methods that make a new value, that are readers in the program: attributes, `@x`, `@x ||= …`"
  def reader_names(classes), do: for({{:held, _, m}, iv} <- held_readers(classes), iv != :none, do: m)

  # {:held, class, name} -> the ivar whose value such a reader gives; :none for a method that may give something else,
  # whose changed answer is dropped, as a core value's is
  defp held_readers(classes) do
    for {c, k} <- classes,
        {owner, m, iv} <-
          for({m, d} <- k.smethods, RuBEAM.Mutation.fresh_name?(m), do: {{:class, c}, m, held_ivar(d)}) ++
            for({a, kind} <- k.attrs, kind != :writer, RuBEAM.Mutation.fresh_name?(a), do: {c, a, String.to_atom("@" <> a)}) ++
            for({m, d} <- k.methods, RuBEAM.Mutation.fresh_name?(m), do: {c, m, held_ivar(d)}),
        into: %{},
        do: {{:held, owner, m}, iv}
  end

  def held_ivar(%{"parameters" => nil, "body" => body}), do: with(%{"name" => iv} <- memo_body(body), do: String.to_atom(iv), else: (_ -> :none))
  def held_ivar(_), do: :none

  defp collect(stmts, main) do
    # every class the program defines, for superclass resolution: an
    # autoloaded superclass (`EachValidator`) may be spliced in after its users
    Process.put({__MODULE__, :all_classes}, MapSet.new(for %{"type" => "class_node", "name" => n} <- stmts, do: n))

    # `Value = ActiveModel::Type::Value` (a class under another name), for
    # superclasses written through the alias: full name -> the class's name
    all = Process.get({__MODULE__, :all_classes})

    aliases =
      for %{"type" => "constant_write_node", "name" => full, "value" => %{"type" => vt} = v} = cw <- stmts,
          vt in ["constant_read_node", "constant_path_node"],
          vname = Namespaces.path_name(v),
          vname != nil,
          target = (cw["__lex"] || [])
                   |> Kernel.++([nil])
                   |> Enum.find_value(fn
                     nil -> if MapSet.member?(all, String.trim_leading(vname, "::")), do: String.trim_leading(vname, "::")
                     cref -> if MapSet.member?(all, cref <> "::" <> vname), do: cref <> "::" <> vname
                   end),
          target != nil,
          into: %{},
          do: {full, target}

    Process.put({__MODULE__, :class_aliases}, aliases)

    Enum.reduce(stmts, {%{}, %{}}, fn
      %{"type" => "class_node", "name" => name} = n, {classes, top} ->
        if Map.has_key?(classes, name), do: {classes, top}, else: {Map.put(classes, name, class_info(n, classes, main)), top}

      %{"type" => "def_node", "receiver" => nil, "name" => name} = d, {classes, top} ->
        {classes, Map.put(top, name, d)}

      _, acc ->
        acc
    end)
  end

  defp inherited_const(_cref, _sname, _classes, _known?, 0), do: nil

  defp inherited_const(cref, sname, classes, known?, n) do
    case classes[cref] do
      %{sup: sup} when is_binary(sup) and sup != "Object" ->
        full = sup <> "::" <> sname
        if known?.(full), do: full, else: inherited_const(sup, sname, classes, known?, n - 1)

      _ ->
        nil
    end
  end

  defp class_info(n, classes, main) do
    name = n["name"]
    lex = n["__lex"] || [name]

    sup =
      cond do
        n["__module"] ->
          nil

        # a reopened builtin keeps its real superclass (Object < BasicObject)
        n["superclass"] == nil and RuBEAM.Values.builtin?(name) ->
          RuBEAM.Values.builtin_superclass(name)

        n["superclass"] == nil ->
          "Object"

        sname = Namespaces.path_name(n["superclass"]) ->
          # resolved in the enclosing lexical scope, like Ruby (`::Chat` at the top)
          lex = if Namespaces.rooted?(n["superclass"]), do: [name], else: lex
          aliases = Process.get({__MODULE__, :class_aliases}, %{})

          known? = fn full -> Map.has_key?(classes, full) or (full != name and MapSet.member?(Process.get({__MODULE__, :all_classes}), full)) end

          Enum.find_value(tl(lex) ++ [nil], fn
            nil -> Map.get(aliases, sname, sname)
            cref ->
              full = cref <> "::" <> sname

              cond do
                known?.(full) -> full
                Map.has_key?(aliases, full) -> aliases[full]
                true -> nil
              end
          end)
          |> then(fn found ->
            # then the ancestors of the innermost enclosing class, as Ruby looks
            # (`class EmptyScope < EmptyLinkedList` in `class Scope < LinkedList`, rake)
            cond do
              known?.(found) or RuBEAM.Values.builtin?(found) -> found
              up = tl(lex) != [] && inherited_const(hd(tl(lex)), sname, classes, known?, 8) -> up
              true -> Namespaces.renamed(sname, tl(lex), known?) || found
            end
          end)

        # `class X < DelegateClass(Y)` (stdlib or ActiveSupport::Delegation's):
        # a SimpleDelegator, as in shims/delegate.rb
        match?(%{"type" => "call_node", "name" => "DelegateClass"}, n["superclass"]) ->
          "SimpleDelegator"

        true ->
          if collect?(),
            do: (report(%Unsupported{message: "computed superclass (line #{n["line"]})"}); nil),
            else: unsupported(n["superclass"], "computed superclass: name the class, or make this one with Class.new(superclass) at run time")
      end

    cond do
      sup == nil or Map.has_key?(classes, sup) or MapSet.member?(Process.get({__MODULE__, :all_classes}), sup) or sup in ["Object", "Hash", "Array", "String"] or sup in @exc_builtins or
          (RuBEAM.Values.builtin?(name) and n["superclass"] == nil) or
          RuBEAM.Values.builtin_exception?(sup) or
          # `class Duration < Numeric`, `class BasicSocket < IO`: an object class
          # under a builtin one (whose methods it doesn't get as values would)
          RuBEAM.Values.builtin?(sup) or sup in ["Numeric", "IO", "Comparable", "Struct"] -> :ok
      collect?() -> report(%Unsupported{message: "superclass #{sup} (line #{n["line"]})", line: n["line"]})
      true -> unsupported(n, "superclass #{sup}")
    end

    mod = Module.concat(main, "C_" <> String.replace(name, "::", "__"))
    info = %{name: name, sup: sup, mod: mod, methods: %{}, smethods: %{}, attrs: [], attr_lines: %{}, vis: %{}, svis: %{}, line: n["line"], lex: lex, module?: n["__module"] == true, includes: n["__includes"] || [], extends: n["__extends"] || [], publics: n["__public_methods"], hidden: n["__private_methods"] || [], removed: [],
             taken: for(%{"name" => m} = d <- List.wrap(n["__takes"]), into: %{}, do: {m, param_list(d)})}

    info = Enum.reduce(body_list(n["body"]), info, fn stmt, info -> class_stmt(stmt, info) end)
    for {m, st} <- info.removed, not is_map_key(info.methods, m), do: refused(st, info)
    Map.delete(info, :removed)
  end

  defp class_stmt(%{"type" => "def_node", "receiver" => nil, "name" => m} = d, info),
    do: %{info | methods: Map.put(info.methods, m, d), vis: Map.delete(info.vis, m)}

  defp class_stmt(%{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => m} = d, info),
    do: %{info | smethods: Map.put(info.smethods, m, d), svis: Map.delete(info.svis, m)}

  defp class_stmt(%{"type" => "call_node", "receiver" => nil, "name" => m, "arguments" => args} = n, info)
       when m in ["attr_reader", "attr_accessor"] do
    names =
      for a <- (args && args["arguments"]) || [] do
        case a do
          %{"type" => "symbol_node", "unescaped" => s} -> s
          %{"type" => "string_node", "unescaped" => s} -> s
          _ -> unsupported(n, "dynamic attr name")
        end
      end

    kind = if m == "attr_reader", do: :reader, else: :accessor
    all = if kind == :accessor, do: names ++ Enum.map(names, &(&1 <> "=")), else: names
    vis = if n["__private"], do: Map.merge(info.vis, Map.new(all, &{&1, n["__private"]})), else: Map.drop(info.vis, all)
    # (in place of a method of that name: an included module's, or one written before)
    %{info | methods: Map.drop(info.methods, all), attrs: info.attrs ++ Enum.map(names, &{&1, kind}), attr_lines: Map.merge(info.attr_lines, Map.new(all, &{&1, n["line"]})), vis: vis}
  end

  defp class_stmt(%{"type" => "call_node", "receiver" => nil, "name" => m, "arguments" => args}, info)
       when m in ["private", "public", "protected", "private_class_method", "public_class_method", "ruby2_keywords"] do
    Enum.reduce((args && args["arguments"]) || [], info, fn
      %{"type" => t} = a, info when t in ["symbol_node", "string_node"] ->
        name = a["unescaped"] || a["value"]

        case m do
          "ruby2_keywords" -> info
          "private_class_method" -> %{info | svis: Map.put(info.svis, name, :private)}
          "public_class_method" -> %{info | svis: Map.put(info.svis, name, :public)}
          _ -> %{info | vis: Map.put(info.vis, name, String.to_atom(m))}
        end

      a, info ->
        class_stmt(a, info)
    end)
  end

  defp class_stmt(%{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => [%{"name" => m}]}}, info)
       when m in ["Comparable", "Enumerable"],
       do: info

  # `remove_method :server_host` ahead of the class's own `def server_host` (without it CRuby warns)
  defp class_stmt(%{"type" => "call_node", "receiver" => nil, "name" => "remove_method", "arguments" => %{"arguments" => names}} = n, info) do
    if Enum.all?(names, &(&1["type"] in ["symbol_node", "string_node"])),
      do: %{info | methods: Map.drop(info.methods, Enum.map(names, & &1["unescaped"])), removed: Enum.map(names, &{&1["unescaped"], n}) ++ info.removed},
      else: refused(n, info)
  end

  defp class_stmt(%{"type" => t}, info) when t in ["symbol_node", "string_node"], do: info

  defp class_stmt(%{"type" => "call_node", "receiver" => nil, "name" => m}, info)
       when m in ~w(private_constant private_class_method public_class_method module_function),
       do: info

  # `begin; 1.dup; rescue TypeError; def duplicable? = false; end`: the methods
  # of an object that can't be copied. Every value can, so it defines nothing
  defp class_stmt(%{"type" => "begin_node", "rescue_clause" => %{"subsequent" => nil}, "ensure_clause" => nil, "else_clause" => nil,
                    "statements" => %{"body" => body}} = n, info) do
    if Enum.all?(body, &match?(%{"type" => "call_node", "name" => "dup", "arguments" => nil}, &1)), do: info, else: refused(n, info)
  end

  defp class_stmt(n, info), do: refused(n, info)

  defp refused(n, info) do
    unsupported(n, "class body statement #{n["type"]} #{n["name"]} in #{info.name}")
  rescue
    e in Unsupported -> if collect?(), do: (report(e); info), else: reraise(e, __STACKTRACE__)
  end

  # builtin class -> method name -> {module, plain fun, mutating fun}: the
  # methods reopened builtins (and their ancestors: Object, Comparable…) add
  defp ext_table(classes) do
    for {b, _} <- Values.base_classes(), into: %{} do
      own =
        b
        |> Values.ancestors(%{classes: classes})
        |> Enum.reverse()
        |> Enum.flat_map(fn c ->
          case classes[c] do
            %Klass{methods: ms} -> for {m, {:compiled, mod, f, false}} <- ms, Values.builtin?(c), do: {m, {mod, f, fname(m)}}
            _ -> []
          end
        end)
        |> Map.new()

      {b, own}
    end
    |> Map.reject(fn {_, m} -> m == %{} end)
  end

  # The constants the program sets: by a statement of their own, or within one of a class's body
  # (`if …; VARY = "vary"; end`, see Namespaces.own_consts)
  defp written_consts(stmts) do
    Enum.flat_map(stmts, fn
      %{"type" => "constant_write_node", "name" => c} -> [c]
      %{"type" => "__module_stmt", "stmt" => st} -> nested_consts(st, [])
      _ -> []
    end)
  end

  defp nested_consts(%{"type" => "constant_write_node", "name" => c} = n, acc), do: nested_consts(n["value"], [c | acc])
  defp nested_consts(%{"type" => t}, acc) when t in ["def_node", "class_node", "module_node", "singleton_class_node"], do: acc
  defp nested_consts(%{"type" => _} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> nested_consts(v, acc) end)
  defp nested_consts(l, acc) when is_list(l), do: Enum.reduce(l, acc, &nested_consts/2)
  defp nested_consts(_, acc), do: acc

  # (a method an included module brings is behind the core class's own)
  defp check_sealed(classes) do
    defs =
      # (`equal?` is sealed in every class)
      (for {c, %{methods: ms}} <- classes, {m, d} <- ms, Values.builtin?(c) or m == "equal?", do: {c, m, d}) ++
        for({c, %{smethods: ms}} <- classes, {m, d} <- ms, do: {RuBEAM.Runtime.singleton_key(c), m, d})

    # (but one a program includes into Object comes before Kernel's)
    for {c, m, d} <- defs, is_map(d) and (d["__copied"] != true or c == "Object") do
      if RuBEAM.Sealed.sealed?(c, m), do: Process.put(:rubeam_err_line, d["line"])
      RuBEAM.Sealed.check!(c, m)
    end
  end

  defp ext_names(classes) do
    for {name, c} <- classes, RuBEAM.Values.builtin?(name), {m, _} <- c.methods, into: MapSet.new(), do: m
  end

  defp schema_readers(file, stmts, classes) do
    with path when path != nil <- RuBEAM.SchemaReaders.path(file) do
      # (a changed cache compiles the program again: RuBEAM.Cache.store)
      Process.put(:rubeam_extra_sources, [path | Process.get(:rubeam_extra_sources) || []])
      src = RuBEAM.SchemaReaders.source(classes, stmts, RuBEAM.SchemaReaders.tables(path), &chain_defines?(classes, &1, &2))
      if System.get_env("RUBEAM_DEBUG_SCHEMA"), do: IO.puts(:stderr, "[schema readers] #{path}\n#{src}")
      src
    end
  end

  # Object's methods a column may share: the builtin is compiled in, so the
  # column keeps Rails' reader
  @object_names ~w(class hash display method methods send object_id freeze frozen? dup clone inspect to_s format type
                   then tap itself instance_variables public_send respond_to? is_a? kind_of? nil? test sleep open print
                   puts p system exit raise fail catch throw loop lambda proc binding caller require load trap)

  # how a model gets a method named n at compile time: :own (its own body
  # alone: Rails' reader is its `super`), true (anything else: no reader is
  # compiled) or false
  defp chain_defines?(_classes, _c, n) when n in @object_names, do: true

  defp chain_defines?(classes, c, n) do
    k = classes[c]

    cond do
      k == nil -> false
      List.keymember?(k.attrs, n, 0) -> true
      Enum.any?(k.includes, &(classes[&1] && Map.has_key?(classes[&1].methods, n))) -> true
      inherits?(classes, k.sup, n) -> true
      match?(%{^n => %{"__copied" => true}}, k.methods) -> true
      Map.has_key?(k.methods, n) -> :own
      true -> false
    end
  end

  defp inherits?(_classes, nil, _n), do: false

  defp inherits?(classes, c, n) do
    case classes[c] do
      nil -> false
      k -> Map.has_key?(k.methods, n) or List.keymember?(k.attrs, n, 0) or inherits?(classes, k.sup, n)
    end
  end

  defp user_names(classes) do
    classes
    |> Map.values()
    |> Enum.flat_map(fn c -> Map.keys(c.methods) ++ Enum.map(c.attrs, &elem(&1, 0)) end)
    |> Enum.reject(&(&1 == "initialize"))
    # (one that a macro defines as the program runs)
    |> then(&if(RuBEAM.Sent.found_own?(), do: ["send" | &1], else: &1))
    |> MapSet.new()
  end

  # name -> [{class, :private or :protected, the def's line}], for each class
  # whose `name` (an instance method; {:s, name}: a class method) can't be called
  # from outside. Calls of other names need no check, nor code for one.
  @always_private ~w(initialize initialize_copy initialize_clone initialize_dup respond_to_missing?)
  defp hidden_names(classes) do
    ctx = %{classes: classes}

    for {c, _} <- classes, infos = chain(ctx, c),
        {kind, vis} <- [methods: :vis, smethods: :svis],
        name <- infos |> Enum.flat_map(&own_hidden(&1, kind, vis)) |> Enum.uniq(),
        {v, line} when v != :public <- [visibility(infos, kind, vis, name)] do
      {if(kind == :methods, do: name, else: {:s, name}), {c, v, line}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp own_hidden(info, kind, vis) do
    for({m, d} <- Map.fetch!(info, kind), def_visibility(kind, m, d) != :public, do: m) ++
      for({m, v} <- Map.get(info, vis, %{}), v != :public, do: m)
  end

  defp def_visibility(:methods, m, _) when m in @always_private, do: :private
  defp def_visibility(_, _, d), do: (is_map(d) && d["__private"]) || :public

  defp visibility(infos, kind, vis, name) do
    Enum.find_value(infos, {:public, nil}, fn info ->
      d = Map.fetch!(info, kind)[name]

      cond do
        v = Map.get(info, vis, %{})[name] -> {v, d && d["line"]}
        d != nil -> {def_visibility(kind, name, d), is_map(d) && d["line"]}
        kind == :methods and List.keymember?(info.attrs, String.trim_trailing(name, "="), 0) -> {:public, nil}
        true -> nil
      end
    end)
  end

  # The classes where a call of `name` on another object doesn't reach the
  # method. (A protected one it does from a method of a class that has it.)
  defp hidden(ctx, name) do
    case ctx.hidden do
      %{^name => [_ | _] = found} ->
        kind = if is_binary(name), do: :instance, else: :class
        ours = if ctx.kind == kind and ctx.class != nil, do: Enum.map(chain(ctx, ctx.class), & &1.name), else: []
        lines = for {c, :protected, l} <- found, c in ours, do: l
        for {c, v, l} <- found, v == :private or l not in lines, do: c

      _ ->
        []
    end
  end

  # A call through the runtime of a name private somewhere: those classes'
  # objects are turned away first. {clauses, for a case on the receiver}
  defp hidden_clauses(ctx, name, aq, kw, bq, wrap \\ & &1) do
    turned = fn r -> wrap.(quote(do: RT.hidden_call(env(), rb_self, unquote(r), unquote(name), unquote(aq), unquote(kw), unquote(bq)))) end
    r = Macro.var(:hidden_r, __MODULE__)

    objects =
      case listed(ctx, hidden(ctx, name)) do
        [] -> []
        cs -> ({pat, guard} = class_in(ctx, cs); quote(do: (unquote(pat) = unquote(r) when unquote(guard) -> unquote(turned.(r)))))
      end

    classes =
      case listed(ctx, hidden(ctx, {:s, name})) do
        [] -> []
        cs -> quote(do: ({:class, c} = unquote(r) when c in unquote(Enum.sort(cs)) -> unquote(turned.(r))))
      end

    objects ++ classes
  end

  # The clauses for what a library's class doesn't list (listed/2): after the classes
  # it does, and before the clause for the rest, which takes an object for one whose
  # class has no such method.
  defp unlisted_clauses(%{own: nil}, _, _, _, _), do: []

  defp unlisted_clauses(ctx, name, aq, kw, bq) do
    r = Macro.var(:hidden_r, __MODULE__)
    turned = quote(do: RT.hidden_call(env(), rb_self, unquote(r), unquote(name), unquote(aq), unquote(kw), unquote(bq)))

    objects =
      cond do
        hidden(ctx, name) != [] -> quote(do: (%RuBEAM.Obj{mod: m} = unquote(r) when m != nil -> unquote(turned)))
        # (RT.call finds it, or the attr_writer)
        String.ends_with?(name, "=") -> []
        true -> quote(do: (%RuBEAM.Obj{mod: m} = unquote(r) when m != nil -> unquote(dyn_call(quote(do: m), fname(name), [r, aq, kw, bq]))))
      end

    objects ++ if(hidden(ctx, {:s, name}) != [], do: quote(do: ({:class, _} = unquote(r) -> unquote(turned))), else: [])
  end

  # The classes a call lists, to call their method directly. Code of a library lists the
  # library's only, in a quick compile: with `User` in them, ActiveRecord::Base was another
  # module in every program, and each test compiled its own. The program's own classes go
  # the way of one made while running, which is slower.
  defp listed(%{own: nil}, cs), do: cs
  defp listed(%{own: own}, cs), do: Enum.reject(cs, &MapSet.member?(own, &1))

  defp guard_hidden(r, call, %{own: own} = ctx, name, aq, kw, bq, wrap) when own != nil do
    turned = wrap.(quote(do: RT.hidden_call(env(), rb_self, unquote(r), unquote(name), unquote(aq), unquote(kw), unquote(bq))))
    clauses = hidden_clauses(ctx, name, aq, kw, bq, wrap)
    rest = quote(do: (_ -> if(RT.hidden?(env(), rb_self, unquote(r), unquote(name)), do: unquote(turned), else: unquote(call))))
    if hidden(ctx, name) == [] and hidden(ctx, {:s, name}) == [], do: call, else: {:case, [], [r, [do: clauses ++ rest]]}
  end

  defp guard_hidden(r, call, ctx, name, aq, kw, bq, wrap) do
    case hidden_clauses(ctx, name, aq, kw, bq, wrap) do
      [] -> call
      clauses -> {:case, [], [r, [do: clauses ++ quote(do: (_ -> unquote(call)))]]}
    end
  end

  defp other_names(classes) do
    for {_, c} <- classes, n <- Map.keys(c.smethods) ++ for({a, k} <- c.attrs, k != :reader, do: a <> "="), into: MapSet.new(), do: n
  end

  # (`o.x = v` is v, whatever the method, or method_missing, answered)
  defp setter_value(name, [_ | _] = aq, q) do
    if String.ends_with?(name, "=") and name not in ~w(== != <= >= ===),
      do: quote(do: (unquote(q); unquote(List.last(aq)))),
      else: q
  end

  defp setter_value(_, _, q), do: q

  defp visibilities(methods, vis) do
    m = Map.merge(for({m, %{"__private" => v}} <- methods, into: %{}, do: {m, v}), vis)
    if map_size(m) > 0, do: m
  end

  # Interpreter-compatible program table so the core library (is_a?, ===,
  # inspect, <=>, ...) can call back into compiled methods.
  defp program(classes, top, main, stmts) do
    base = Values.base_classes()

    # where each method is defined, by class module, for Runtime.def_line: a
    # class module's frames carry no line of their own. (Compressed, as the
    # parameter lists below: the program's table is a literal loaded with it,
    # and these are read only for a protected call or Method#parameters. In the
    # bench app 1.7 MB -> 355 KB, and 2.6 MB -> 277 KB)
    def_lines =
      for({_, c} <- classes, {kind, ms} <- [i: c.methods, s: c.smethods], {m, d} <- ms,
          is_map(d) and is_integer(d["line"]), do: {c.mod, {{kind, m}, d["line"]}})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {mod, lines} -> {mod, Values.zterm(Map.new(lines))} end)

    base =
      Enum.reduce(classes, base, fn {name, c}, acc ->
        Map.put(acc, name, %Klass{
          name: name,
          superclass: c.sup,
          mod: c.mod,
          methods: Map.new(c.methods, fn {m, _} -> {m, {:compiled, c.mod, plain_if_mut(m, fname(m)), false}} end),
          module?: c[:module?] == true,
          # (a module's, which are compiled in its includers: super_method's parameters)
          params: Values.zterm(Map.merge(Map.get(c, :taken, %{}), Map.new(c.methods, fn {m, d} -> {m, param_list(d)} end))),
          sparams: Values.zterm(Map.new(c.smethods, fn {m, d} -> {m, param_list(d)} end)),
          smethods: Map.new(c.smethods, fn {m, _} -> {m, {:compiled, c.mod, plain_if_mut(m, sname(m)), false}} end),
          attrs: c.attrs,
          privates: visibilities(c.methods, Map.merge(Map.new(c[:hidden] || [], &{&1, :private}), Map.get(c, :vis, %{}))),
          sprivates: visibilities(c.smethods, Map.get(c, :svis, %{})),
          # (a module's methods live in its includers: the names its body defines)
          own: Map.get(c, :publics) || for({m, d} <- c.methods, d["__copied"] != true and not String.starts_with?(m, "__"), do: m),
          # a reopened builtin keeps its core includes (String: Comparable)
          includes: Enum.uniq(((acc[name] && acc[name].includes) || []) ++ c.includes),
          extends: c.extends
        })
      end)

    object = base["Object"]
    top_methods = Map.new(top, fn {m, _} -> {m, {:compiled, main, plain_if_mut(m, fname(m)), true}} end)
    # Module#constants: constant and class names by their enclosing module
    names =
      written_consts(stmts) ++ Map.keys(classes)

    # (without a body's locals, see Namespaces.locals_to_consts)
    const_names =
      names
      |> Enum.uniq()
      |> Enum.map(&{parent_name(&1), &1 |> String.split("::") |> List.last()})
      |> Enum.reject(&match?({_, "LOCAL__" <> _}, &1))
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    top_params = Map.new(top, fn {m, d} -> {m, param_list(d)} end)
    params = if top_params == %{}, do: object.params, else: Values.zterm(Map.merge(Values.unz(object.params), top_params))
    classes = Map.put(base, "Object", %{object | methods: Map.merge(object.methods, top_methods), params: params})

    ext = ext_table(classes)
    %{classes: classes, consts: %{}, main: main, top: top_methods, const_names: const_names, ext: ext, ext_by_name: ext_by_name(ext), def_lines: def_lines}
  end

  # the extension table by name, then class (Runtime.ext): most names called
  # on a core value have no extension, which one lookup of the name tells
  defp ext_by_name(ext) do
    for {c, ms} <- ext, {m, e} <- ms, reduce: %{} do
      acc -> Map.update(acc, m, %{c => e}, &Map.put(&1, c, e))
    end
  end

  defp parent_name(full) do
    case String.split(full, "::") do
      [_] -> "Object"
      parts -> parts |> Enum.drop(-1) |> Enum.join("::")
    end
  end

  defp fname(m), do: String.to_atom("rb_" <> m)
  defp plain_if_mut(m, fun), do: if(Map.has_key?(RuBEAM.Mutation.get(), m), do: plain(fun), else: fun)
  defp plain(fun), do: String.to_atom(Atom.to_string(fun) <> "__plain")
  defp pos(fun), do: String.to_atom("p" <> Atom.to_string(fun))

  defp vec_key(%{kind: :class, class: c}, name) when c != nil, do: {c, "self." <> name}
  defp vec_key(ctx, name), do: {ctx.class || :top, name}

  defp positional(ps), do: ps.req ++ Enum.map(ps.opt, &elem(&1, 0))

  defp simple_def?(%{"parameters" => ps}) do
    ps = RuBEAM.Interpreter.params(ps)
    ps.opt == [] and ps.rest == nil and (ps.kw == [] and ps.kwrest == nil)
  end

  defp simple_def?(_), do: false

  # Call `fun` on `mod` — positionally if the target is simple, args are a plain
  # list of the right length and no keywords are passed.
  defp target_call(mod, fun, d, [recv, aq, kw, bq]) do
    cond do
      is_list(aq) and kw == nil and positional_arity?(d, length(aq)) ->
        dyn_call(mod, pos(fun), [recv | aq] ++ [bq])

      vals = is_list(aq) && kw_entry_args(d, length(aq), kw) ->
        dyn_call(mod, kfun(fun), [recv | aq] ++ vals ++ [bq])

      true ->
        dyn_call(mod, fun, [recv, aq, kw, bq])
    end
  end

  # The keyword entry's arguments for a call with these literal keywords, in
  # the parameters' order (:__rubeam_nokw__ for an optional one not given),
  # or nil. Only values already named (once) or constant: the entry takes them
  # in the parameters' order, not the call's.
  defp kw_entry_args(%{"parameters" => _} = d, npos, kw) do
    # (none given: the entry too, with every default)
    with given when is_list(given) <- if(kw == nil, do: [], else: literal_kw(kw)),
         true <- Enum.all?(given, fn {_, q} -> const_q?(q) or var_q?(q) end),
         true <- kw_entry?(d),
         ps = RuBEAM.Interpreter.params(d["parameters"]),
         true <- npos == length(ps.req),
         names = Enum.map(ps.kw, &elem(&1, 0)),
         keys = Enum.map(given, &elem(&1, 0)),
         true <- keys == Enum.uniq(keys) and Enum.all?(keys, &(&1 in names)),
         true <- Enum.all?(ps.kw, fn {k, default} -> default != :required or k in keys end) do
      Enum.map(ps.kw, fn {k, _} ->
        case List.keyfind(given, k, 0) do
          {_, q} -> q
          nil -> :__rubeam_nokw__
        end
      end)
    else
      _ -> nil
    end
  end

  defp kw_entry_args(_, _, _), do: nil

  # A def with a keyword entry (krb_x): required positional parameters and
  # keywords, nothing else that binds from the argument lists, and no zsuper
  # (which passes the lists on as they came)
  defp kw_entry?(%{"parameters" => _} = d) do
    ps = RuBEAM.Interpreter.params(d["parameters"])

    ps.kw != [] and ps.opt == [] and ps.rest == nil and ps.kwrest == nil and d["signature"] == nil and
      not zsuper?(d["body"])
  end

  defp kw_entry?(_), do: false

  defp zsuper?(%{"type" => "forwarding_super_node"}), do: true
  defp zsuper?(%{"type" => t}) when t in ~w(def_node class_node module_node), do: false
  defp zsuper?(%{} = node), do: node |> Types.children() |> Enum.any?(&zsuper?/1)
  defp zsuper?(_), do: false

  defp kfun(fun), do: String.to_atom("k" <> Atom.to_string(fun))

  # Does the def have a positional entry point taking n arguments? Simple defs have
  # one for exactly their arity; unsigned defs with optional params (optional_def)
  # have one per accepted arity.
  defp positional_arity?(%{"parameters" => _} = d, n) do
    ps = RuBEAM.Interpreter.params(d["parameters"])
    nreq = length(ps.req)

    cond do
      ps.rest != nil or (ps.kw != [] or ps.kwrest != nil) -> false
      ps.opt == [] -> n == nreq
      true -> Types.parse_sig(d["signature"]) == nil and n >= nreq and n <= nreq + length(ps.opt)
    end
  end

  defp positional_arity?(_, n), do: n == 0
  defp sname(m), do: String.to_atom("rs_" <> m)

  # Walk the user class chain: [info, parent_info, ...]
  defp chain(ctx, name) do
    case ctx.classes[name] do
      nil -> []
      info -> [info | chain(ctx, info.sup)]
    end
  end

  defp find_method(ctx, cname, m, kind \\ :methods), do: find_method_up(ctx, cname, m, kind, nil)

  # (up the chain without making it: a big program asks a few million times)
  defp find_method_up(ctx, cname, m, kind, last) do
    case ctx.classes do
      %{^cname => info} ->
        cond do
          is_map_key(Map.fetch!(info, kind), m) -> {:method, info}
          kind == :methods and List.keymember?(info.attrs, m, 0) -> {:attr, info}
          true -> find_method_up(ctx, info.sup, m, kind, info)
        end

      _ ->
        if kind == :methods and last != nil, do: find_past_core(ctx, last.sup, m)
    end
  end

  # What only depends on the program's classes and a name, asked again at every
  # call of that name: each class's code is generated by a process of its own,
  # so the answers are in a table for all of them, while they are
  # (compile_modules: the classes don't change by then). Only answers made of
  # names: a class's info is its syntax tree, which reading would copy.
  # ({table, program}: of what's compiled as it runs, see RuBEAM.Cache.with_ctx. Without
  # one, each module_eval went over a Rails app's 9,800 classes again for every call in it)
  defp once_a_program(key, fun) do
    case :erlang.get(:rubeam_answers) do
      :undefined -> fun.()
      {tab, main} -> once_in(tab, {main, key}, fun)
      tab -> once_in(tab, key, fun)
    end
  end

  defp once_in(tab, key, fun) do
    case :ets.lookup(tab, key) do
      [{_, v}] -> v
      [] -> (v = fun.(); :ets.insert(tab, {key, v}); v)
    end
  end

  # A class whose superclass is a core one (`class MyError < StandardError`) has
  # what the program added to that one's ancestors: `class Object; def try`. (Not
  # what the core class has itself, which comes first.)
  defp find_past_core(ctx, core, m) do
    if core not in [nil, "Object", "BasicObject"] and RuBEAM.Values.builtin?(core) do
      cores = core |> Stream.iterate(&RuBEAM.Values.builtin_superclass/1) |> Enum.take_while(&(&1 != nil))

      own? =
        RuBEAM.MethodTables.object?(m) or RuBEAM.MethodTables.responds?(core, m) == true or
          ("Exception" in cores and RuBEAM.MethodTables.exception?(m))

      unless own?, do: Enum.find_value(cores, &(ctx.classes[&1] && find_method(ctx, &1, m)))
    end
  end

  # Classes where `name` resolves to a plain attr_reader (closed world: nothing can
  # override it later), so a read can be inlined as an ivar fetch.
  defp attr_classes(ctx, name) do
    once_a_program({:attr, name}, fn ->
      for {c, _} <- ctx.classes, match?({:attr, _}, find_method(ctx, c, name)), do: c
    end)
  end

  # Classes where the writer `name` ("y=") resolves to an attr_accessor's (the
  # writers compiled for each class, which a method defined at run time can't
  # replace: check_override!)
  defp accessor_classes(ctx, name) do
    if String.ends_with?(name, "=") and name not in ["[]=", "==", "!=", "===", "<=", ">="] do
      a = String.trim_trailing(name, "=")

      once_a_program({:accessor, name}, fn ->
        for {c, _} <- ctx.classes,
            Enum.find_value(chain(ctx, c), fn info ->
              cond do
                Map.has_key?(info.methods, name) -> :method
                List.keymember?(info.attrs, a, 0) -> if(List.keyfind(info.attrs, a, 0) == {a, :accessor}, do: :accessor, else: :other)
                true -> nil
              end
            end) == :accessor,
            do: c
      end)
    else
      []
    end
  end

  # Closed world: every class that responds to `name`, with the module that owns
  # the implementation. Call sites switch on the class and make *static* calls
  # (a dynamic `mod.fun()` costs an export-table lookup per call).
  @max_static 12
  defp static_clauses(ctx, name, among, call_args, apart \\ []) do
    targets = static_targets(ctx, name, among, apart)

    if targets != nil and length(targets) <= @max_static do
      targets
      |> Enum.map(fn {c, {kind, owner}} -> {c, {kind, ctx.classes[owner]}} end)
      |> Enum.group_by(fn {_, r} -> r end, fn {c, _} -> c end)
      |> Enum.flat_map(fn {{kind, owner}, cs} ->
        call =
          if kind == :method,
            do: target_call(owner.mod, fname(name), owner.methods[name], call_args),
            else: dyn_call(owner.mod, fname(name), call_args)

        {pat, guard} = class_in(ctx, cs)
        quote(do: (unquote(pat) when unquote(guard) -> unquote(call)))
      end)
    end
  end

  # [{class, {:method or :attr, whose it is}}] of the program's classes (:all), or of a
  # class and those under it ({:below, class}), or nil: too many to list.
  # (Every call site asks this: it's worked out once a name, and only as many are kept as
  # can be few enough without the `apart`. Going over the classes at each site was 70% of
  # the time to generate the code of a program of 9,800.)
  @max_kept 64
  defp static_targets(ctx, name, among, apart) do
    kept =
      once_a_program({:targets, name, among, ctx.own == nil}, fn ->
        few = targets_of(ctx, name, among)
        if length(few) <= @max_kept, do: few, else: :many
      end)

    cond do
      kept == :many and apart == [] -> nil
      apart == [] -> kept
      true -> Enum.reject(if(kept == :many, do: targets_of(ctx, name, among), else: kept), fn {c, _} -> c in apart end)
    end
  end

  defp targets_of(ctx, name, among) do
    owners = method_owners(ctx, name)
    cs = case among do :all -> Map.keys(owners); {:below, c} -> subclasses(ctx, c) end
    for c <- listed(ctx, cs), o = owners[c], do: {c, o}
  end

  # each class with a method of that name: class => {:method or :attr, whose it is}
  defp method_owners(ctx, name) do
    once_a_program({:owners, name}, fn ->
      for {c, _} <- ctx.classes, {kind, owner} <- [find_method(ctx, c, name)], into: %{}, do: {c, {kind, owner.name}}
    end)
  end

  defp subclasses(ctx, c) do
    once_a_program({:subclasses, c}, fn ->
      for {name, _} <- ctx.classes, Enum.any?(chain(ctx, name), &(&1.name == c)), do: name
    end)
  end

  # ===================================================================
  # Modules
  # ===================================================================

  # The program's env (its class table) and the names with the mutating calling
  # convention are one literal each, in a module of their own that the others
  # call. It's compiled from Core Erlang, where a term is a literal as it is:
  # written as Elixir code, the table of a big program (a million words) took
  # over a minute to expand, type check and fold back into the same literal.
  defp env_module(main), do: Module.concat(main, "Env__")

  defp compile_env(ctx, env) do
    mod = env_module(ctx.main)
    mut = Map.new(ctx.mut, fn {n, m} -> {n, m.inout} end)
    fun = fn name, term -> {:cerl.c_fname(name, 0), :cerl.c_fun([], :cerl.abstract(term))} end
    x = :cerl.c_var(:x)
    # (what the Erlang compiler adds to a module written in Erlang)
    info = fn args -> :cerl.c_call(:cerl.c_atom(:erlang), :cerl.c_atom(:get_module_info), [:cerl.c_atom(mod) | args]) end

    defs = [
      fun.(:__env__, env),
      fun.(:__mut__, mut),
      {:cerl.c_fname(:module_info, 0), :cerl.c_fun([], info.([]))},
      {:cerl.c_fname(:module_info, 1), :cerl.c_fun([x], info.([x]))}
    ]

    core = :cerl.c_module(:cerl.c_atom(mod), Enum.map(defs, &elem(&1, 0)), defs)
    {:ok, ^mod, beam} = :compile.forms(core, [:from_core, :binary, :no_copt])
    {:module, ^mod} = :code.load_binary(mod, ~c"#{mod}", beam)
    [{mod, beam}]
  end

  defp env_ref(main) do
    quote do
      @compile {:inline, env: 0}
      defp env, do: unquote(env_module(main)).__env__()
    end
  end

  # Object's own methods that programs also define: most classes don't, so a call
  # asks first whether the class has one (RT.obj_core_call, RT.mcall_core). Any
  # other method a class neither defines nor inherits goes through the module's
  # $handle_undefined_function, which does the same thing, more slowly.
  @core_names ~w(== != === eql? equal? hash to_s inspect nil? is_a? kind_of? instance_of? respond_to? <=> freeze frozen? dup class
                 then __rubeam_tap tap itself)

  # Does a class get a stub calling the method it inherits? Not for what every
  # class inherits from Object (the gems' extensions of it, and the hidden
  # methods of define_method blocks): in a program with 2,000 classes those were
  # half of all its functions. They too go through $handle_undefined_function.
  # (but for the core methods, where not having one means nobody defines it)
  defp forwarded?(n, found) when n in @core_names, do: found != nil
  defp forwarded?(_n, {_, %{name: "Object"}}), do: false
  defp forwarded?(_n, found), do: found != nil

  defp missing_handler(main) do
    quote do
      def unquote(:"$handle_undefined_function")(fun, args),
        do: RT.missing_method(env(), __MODULE__, fun, args, unquote(main).__mut__())

      # names using the mutating calling convention ({value, self, inout})
      def __mut__, do: unquote(main).__mut__()
    end
  end

  # `def initialize(x, y) = (@x = x; @y = y)` and friends: when initialize only
  # assigns ivars from expressions that never touch self, compute the values into
  # locals and build the ivars map in one go instead of growing it per assignment.
  @self_touching ~w(self_node instance_variable_read_node instance_variable_write_node instance_variable_operator_write_node
                    instance_variable_or_write_node super_node forwarding_super_node yield_node)
  defp pure_init(%{"body" => body} = d) do
    stmts = body_list(body)

    pure? =
      stmts != [] and
        Enum.all?(stmts, fn
          %{"type" => "instance_variable_write_node", "value" => v} -> not touches_self?(v)
          _ -> false
        end)

    if pure? do
      keys = stmts |> Enum.map(& &1["name"]) |> Enum.uniq()
      local = &("__iv" <> &1)

      writes =
        Enum.map(stmts, fn st ->
          %{"type" => "local_variable_write_node", "name" => local.(st["name"]), "value" => st["value"], "line" => st["line"]}
        end)

      pairs = Enum.map(keys, &{String.to_atom(&1), v(local.(&1))})

      build = %{
        "type" => "__q__",
        "q" =>
          quote do
            rb_self = %{
              rb_self
              | ivars:
                  case :erlang.map_get(:ivars, rb_self) do
                    m when map_size(m) == 0 -> unquote({:%{}, [], pairs})
                    m -> unquote(if(RuBEAM.Holder.mode(), do: quote(do: RuBEAM.Holder), else: Map)).merge(m, unquote({:%{}, [], pairs}))
                  end
            }
          end
      }

      %{d | "body" => %{"type" => "statements_node", "body" => writes ++ [build]}}
    else
      d
    end
  end

  defp touches_self?(%{"type" => t}) when t in @self_touching, do: true
  defp touches_self?(%{"type" => "call_node", "receiver" => nil, "name" => n} = node),
    do: n not in @kernel or Enum.any?(Types.children(node), &touches_self?/1)

  defp touches_self?(%{"type" => t}) when t in ~w(block_node lambda_node), do: true
  defp touches_self?(%{} = node), do: Enum.any?(Types.children(node), &touches_self?/1)

  # Can a value see this object's state: does it read or write an ivar, use
  # self, a block or yield, here or in a method of the object it calls without a
  # receiver (every definition of it in the class and its subclasses; an
  # attr_reader or a name with none counts as seeing it). `@t = now` in
  # Event#start! can't. Calls on other receivers are taken as they are in
  # touches_self?.
  defp sees_self?(ctx, node), do: sees_self?(ctx, node, MapSet.new())

  defp sees_self?(_ctx, %{"type" => t}, _seen) when t in @self_touching, do: true
  defp sees_self?(_ctx, %{"type" => t}, _seen) when t in ~w(block_node lambda_node block_argument_node forwarding_arguments_node), do: true

  defp sees_self?(ctx, %{"type" => "call_node", "receiver" => nil, "name" => n} = node, seen) do
    (n not in @kernel and self_method_sees_self?(ctx, n, seen)) or Enum.any?(Types.children(node), &sees_self?(ctx, &1, seen))
  end

  defp sees_self?(ctx, %{} = node, seen), do: Enum.any?(Types.children(node), &sees_self?(ctx, &1, seen))
  defp sees_self?(_ctx, _node, _seen), do: false

  defp self_method_sees_self?(ctx, n, seen) do
    cond do
      MapSet.member?(seen, n) -> false
      ctx.class == nil -> true
      true ->
        seen = MapSet.put(seen, n)

        [ctx.class | subclasses(ctx, ctx.class)]
        |> Enum.map(&find_method(ctx, &1, n))
        |> Enum.uniq()
        |> Enum.any?(fn
          {:method, info} ->
            d = info.methods[n]
            sees_self?(ctx, d["parameters"], seen) or sees_self?(ctx, d["body"], seen)

          _ ->
            true
        end)
    end
  end

  # what a class and a module have as well: self may be one, whose ivars are its own
  @of_classes_too ~w(Object Kernel Module Class)
  # (and what's eval'd into a module that a class extends)
  defp of_classes_too?(ctx), do: ctx.class in @of_classes_too or is_map_key(ctx, :extends_class)

  # Templates are methods of ActionView::Base. An application's few hundred made it one
  # module that took minutes and gigabytes to compile, on one core: with more than
  # @views_apart they're in modules of their own, up to 64, and the class has a function
  # for each that calls it there. (Generated code calls its class's methods by the
  # module's name, so it can be in any.)
  @views_apart 8
  defp view_modules(%{name: "ActionView::Base", methods: methods}) do
    n = Enum.count(methods, fn {m, _} -> template?(m) end)
    if n > @views_apart, do: Enum.find([8, 16, 32], 64, &(n <= &1 * 10))
  end

  defp view_modules(_), do: nil

  defp template?(m), do: String.starts_with?(m, "__tpl_")
  defp views_mod(mod, i), do: :"#{mod}.Views#{i}"
  # (by its path: an edited template changes one module)
  defp view_module("__tpl_" <> hash, n), do: hash |> binary_part(0, 6) |> String.to_integer(16) |> rem(n)

  defp views_module(i, info, ctx) do
    ctx = %{ctx | class: info.name, module: info.mod, lex: info.lex, kind: :instance}
    n = view_modules(info)
    methods = for {m, d} <- info.methods, template?(m), view_module(m, n) == i, f <- method_defs(d, fname(m), ctx), do: f

    quote do
      defmodule unquote(views_mod(info.mod, i)) do
        @moduledoc false
        unquote(env_ref(ctx.main))
        unquote_splicing(methods)
      end
    end
  end

  defp class_module(info, ctx, _env) do
    ctx = %{ctx | class: info.name, module: info.mod, lex: info.lex}
    own = info.methods
    apart = view_modules(info)

    methods =
      Enum.flat_map(own, fn
        {"__tpl_" <> _ = m, _} when apart != nil ->
          mod = views_mod(info.mod, view_module(m, apart))

          [
            quote(do: def(unquote(fname(m))(s, a, k, b), do: unquote(mod).unquote(fname(m))(s, a, k, b))),
            quote(do: def(unquote(pos(fname(m)))(s, l, o, b), do: unquote(mod).unquote(pos(fname(m)))(s, l, o, b)))
          ]

        {"initialize", d} -> method_defs(pure_init(d), :rb_initialize, %{ctx | kind: :instance, init?: true})
        {m, d} -> method_defs(d, fname(m), %{ctx | kind: :instance})
      end)

    read_attr = fn a -> elem(node("instance_variable_read_node", %{"name" => "@" <> a}, %{ctx | kind: :instance}), 0) end

    readers =
      for {a, _} <- info.attrs, not Map.has_key?(own, a) do
        if m = ctx.mut[a] do
          quote do
            def unquote(fname(a))(rb_self, [], nil, _),
              do: {unquote(read_attr.(a)), rb_self, unquote(Enum.map(m.inout, fn _ -> nil end))}
          end
        else
        quote do
          def unquote(fname(a))(rb_self, [], nil, _), do: unquote(read_attr.(a))
          def unquote(fname(a))(_, args, _, _), do: RT.arity_error(unquote(a), length(args), "0")
        end
        end
      end

    # an attr_accessor's writer, as RT.missing_method's {:writer, …} did on every
    # call through $handle_undefined_function (Event#payload= on each notification)
    put = fn iv, v ->
      put = quote(do: RuBEAM.Holder.put(rb_self, unquote(iv), unquote(v)))

      if info.name in @of_classes_too,
        do: quote(do: if(is_struct(rb_self, RuBEAM.Obj), do: unquote(put), else: (RT.set_civar(unquote(ctx.main), rb_self, unquote(iv), unquote(v)); rb_self))),
        else: put
    end

    writers =
      for {a, :accessor} <- info.attrs, w = a <> "=", not Map.has_key?(own, w) do
        iv = String.to_atom("@" <> a)
        v = Macro.var(:v, __MODULE__)

        case ctx.mut[w] do
          %{inout: inout} ->
            outs = Enum.map(inout, fn i -> if i == 0, do: v, else: nil end)

            quote do
              def unquote(fname(w))(rb_self, [unquote(v)], _, _), do: {unquote(v), unquote(put.(iv, v)), unquote(outs)}
              def unquote(fname(w))(_, args, _, _), do: RT.arity_error(unquote(w), length(args), "1")
            end

          nil ->
            quote do
              # (a holder's state is in the process dictionary: the write stays)
              def unquote(fname(w))(rb_self, [unquote(v)], _, _), do: (_ = unquote(put.(iv, v)); unquote(v))
              def unquote(fname(w))(_, args, _, _), do: RT.arity_error(unquote(w), length(args), "1")
            end
        end
      end

    defined = MapSet.new(Map.keys(own) ++ Enum.map(info.attrs, &elem(&1, 0)) ++ for({a, :accessor} <- info.attrs, do: a <> "="))

    inherited =
      for n <- ctx.user_names, not MapSet.member?(defined, n),
          found <- [find_method(ctx, info.sup, n)],
          forwarded?(n, found) do
        {_, owner} = found

        quote do
          def unquote(fname(n))(s, a, k, b), do: unquote(owner.mod).unquote(fname(n))(s, a, k, b)
        end
      end

    # builtins calling back into a mutating method (sort -> <=>) get the plain value
    plain =
      for n <- ctx.user_names, Map.has_key?(ctx.mut, n),
          MapSet.member?(defined, n) or forwarded?(n, find_method(ctx, info.sup, n)) do
        quote do
          def unquote(plain(fname(n)))(s, a, k, b), do: elem(unquote(fname(n))(s, a, k, b), 0)
        end
      end ++
        for {n, _} <- info.smethods, Map.has_key?(ctx.mut, n) do
          quote do
            def unquote(plain(sname(n)))(s, a, k, b), do: elem(unquote(sname(n))(s, a, k, b), 0)
          end
        end

    smethods = Enum.flat_map(info.smethods, fn {m, d} -> method_defs(d, sname(m), %{ctx | kind: :class}) end)

    init_owner = Enum.find(chain(ctx, info.name), &Map.has_key?(&1.methods, "initialize"))

    new_body =
      case init_owner do
        nil ->
          root = List.last(chain(ctx, info.name)).sup
          exc? = root != nil and Values.subclass?(root, "Exception", %{classes: Values.base_classes()})

          # (an exception gets its message even from `new`)
          if exc?,
            do: quote(do: RT.default_init(env(), obj, args, kw)),
            else: quote(do: if(args == [] and kw in [nil, []], do: obj, else: RT.default_init(env(), obj, args, kw)))

        o -> quote(do: unquote(o.mod).rb_initialize(obj, args, kw, blk))
      end

    base = value_base(ctx, info.name)

    # `class StringInquirer < String` with no initialize: `new("x")` is the value
    new_body =
      if base && init_owner == nil,
        do: quote(do: RT.value_init(env(), obj, unquote(base), args, kw, blk)),
        else: new_body

    new_obj =
      cond do
        base -> quote(do: RT.value_obj(%RuBEAM.Obj{class: unquote(info.name), mod: __MODULE__}, unquote(base)))
        Enum.any?(chain(ctx, info.name), &("RuBEAM::Shared" in &1.includes)) ->
          quote(do: %RuBEAM.Obj{class: unquote(info.name), mod: __MODULE__, ivars: RuBEAM.Holder.new_shared()})

        RuBEAM.Holder.mode() and holder_class?(ctx, info.name) -> quote(do: %RuBEAM.Obj{class: unquote(info.name), mod: __MODULE__, ivars: RuBEAM.Holder.new()})
        true -> quote(do: %RuBEAM.Obj{class: unquote(info.name), mod: __MODULE__})
      end

    newf =
      quote do
        def __new__(args, kw, blk) do
          _ = blk
          obj = unquote(new_obj)
          unquote(new_body)
        end
      end

    newp =
      case init_owner do
        %{methods: %{"initialize" => d}} = o ->
          if simple_def?(d) do
            ps = Enum.map(RuBEAM.Interpreter.params(d["parameters"]).req, &v/1)

            quote do
              def __newp__(unquote_splicing(ps), blk) do
                obj = unquote(new_obj)
                unquote(o.mod).prb_initialize(obj, unquote_splicing(ps), blk)
              end
            end
          end

        _ ->
          nil
      end

    quote do
      defmodule unquote(info.mod) do
        @moduledoc false
        unquote(env_ref(ctx.main))
        unquote(missing_handler(ctx.main))
        unquote(newf)
        unquote(newp)
        unquote(class_answer(info, ctx))
        unquote_splicing(methods ++ readers ++ writers ++ inherited ++ smethods ++ plain)
      end
    end
  end

  # `x.is_a?(SomeClass)` of an object: its class's superclasses are the same for good, so the class answers itself
  # (a lookup in the table of all such answers took 140 ns, 450 times a page). nil: an object of a class made while
  # running, which has the module of the compiled one it's under. Modules aren't asked for here: they can be included later.
  defp class_answer(info, ctx) do
    up = chain(ctx, info.name)
    root = List.last(up).sup
    names = Enum.map(up, & &1.name) ++ if(root, do: Values.ancestors(root, %{classes: Values.base_classes()}), else: [])

    quote do
      def __is__(_, k) when k in unquote(Enum.map(names, &String.to_atom/1)), do: true
      def __is__(c, _), do: if(c == unquote(info.name), do: false)
    end
  end

  # Top-level statements cut into runs of about @chunk_weight AST nodes,
  # only where no local variable is live across the cut. Each required
  # file's top level is a scope of its own: a local is its file's (the file
  # of the statement's line, see RuBEAM.Loader), so two files' `x` are
  # two variables.
  @chunk_weight 4000
  @lazy_chunk 40
  # (this many of a file's functions are in one module, the next in another: aws-sdk-s3's operations
  # were one module of 134 s, on one core)
  @file_chunks 8
  # a program with more than this at the top level has it in several modules
  @top_weight 40_000

  # (by_file?: also cut where the file changes)
  defp run_chunks(stmts, by_file?) do
    # (what a statement gives to later ones is what it assigns, but in its blocks: a block's
    # parameter is its own. The shims' files count as one, so a parameter's name in two of
    # them kept all between them together, a function that took 8 minutes to compile)
    infos = Enum.map(stmts, fn st -> {st, weight(st, 0), stmt_written(st)} end)
    # locals mentioned at or after each statement. (But for what the compiler names itself, `__set_…`: a
    # statement that writes one needs none from before. A hook's statements, copied into 200 models, each have
    # the same: they tied the models' bodies into one function that took 5 minutes to compile)
    {after_sets, _} =
      infos
      |> Enum.reverse()
      |> Enum.map_reduce(MapSet.new(), fn {st, _, written}, acc ->
        own = MapSet.filter(written, fn {_, n} -> String.starts_with?(n, "__") end)
        then(MapSet.difference(MapSet.union(acc, stmt_locals(st)), own), &{&1, &1})
      end)

    later = after_sets |> Enum.reverse() |> Enum.drop(1) |> Kernel.++([MapSet.new()])
    files = if by_file?, do: Enum.map(stmts, &top_file/1), else: Enum.map(stmts, fn _ -> nil end)
    turns = files |> Enum.zip(Enum.drop(files, 1) ++ [nil]) |> Enum.map(fn {a, b} -> a != b end)

    # (RUBEAM_TIME_MODS: what couldn't be cut, and the variables that tie it)
    told? = System.get_env("RUBEAM_TIME_MODS") != nil

    {chunks, cur, _, _} =
      infos
      |> Enum.zip(Enum.zip(later, turns))
      |> Enum.reduce({[], [], 0, MapSet.new()}, fn {{st, w, ls}, {rest, turn?}}, {chunks, cur, size, seen} ->
        cur = [st | cur]
        size = size + w
        seen = MapSet.union(seen, ls)

        if told? and size >= 4 * @chunk_weight and size - w < 4 * @chunk_weight do
          tied = seen |> MapSet.intersection(rest) |> Enum.take(6) |> Enum.map_join(" ", &elem(&1, 1))
          IO.puts(:stderr, "[time] a big piece of top-level code: #{length(cur)} statements, #{size} nodes, the last at #{RuBEAM.Loader.location("line", st["line"] || 0)} (#{w}) #{st["type"]} #{st["name"]}; tied by: #{tied}")
        end

        if (size >= @chunk_weight or turn?) and MapSet.disjoint?(seen, rest),
          do: {[Enum.reverse(cur) | chunks], [], 0, MapSet.new()},
          else: {chunks, cur, size, seen}
      end)

    chunks = if cur == [], do: chunks, else: [Enum.reverse(cur) | chunks]
    Enum.reverse(chunks)
  end

  defp weight(%{} = n, acc), do: Enum.reduce(n, acc + 1, fn {_, v}, acc -> weight(v, acc) end)
  defp weight(l, acc) when is_list(l), do: Enum.reduce(l, acc, &weight/2)
  defp weight(_, acc), do: acc

  # {file, name} of every local a statement mentions (not inside method bodies)
  defp stmt_locals(%{"line" => line} = st) when is_integer(line), do: locals_in(st, div(line, 1_000_000), MapSet.new())
  defp stmt_locals(st), do: locals_in(st, nil, MapSet.new())

  # {file, name} of those it assigns itself
  defp stmt_written(st) do
    f = if is_integer(st["line"]), do: div(st["line"], 1_000_000)
    MapSet.new(Locals.written(st), &{f, &1})
  end

  defp locals_in(%{"type" => "def_node"}, _f, acc), do: acc
  defp locals_in(%{"type" => "__q__"}, _f, acc), do: acc

  defp locals_in(%{"type" => t, "name" => n} = node, f, acc) when is_binary(n) do
    acc = if String.starts_with?(t, "local_variable") or t in ["required_parameter_node", "optional_parameter_node", "rest_parameter_node"],
            do: MapSet.put(acc, {f, n}), else: acc
    Enum.reduce(node, acc, fn {_, v}, acc -> locals_in(v, f, acc) end)
  end

  defp locals_in(%{} = node, f, acc), do: Enum.reduce(node, acc, fn {_, v}, acc -> locals_in(v, f, acc) end)
  defp locals_in(l, f, acc) when is_list(l), do: Enum.reduce(l, acc, &locals_in(&1, f, &2))
  defp locals_in(_, _f, acc), do: acc

  # The top-level code, cut into functions (chunks), and in a big program into
  # modules ({:top, n}): as one, Campfire's took minutes to compile, on one core,
  # after any change. A file's code is always in the same module, so most are as
  # they were.
  defp top_level(stmts, ctx) do
    ctx = %{ctx | module: ctx.main, kind: :main}
    run_stmts = Enum.reject(stmts, &(&1["type"] == "def_node" and &1["receiver"] == nil))
    run_stmts = drop_first_class_defs(run_stmts, MapSet.new())
    types = Types.infer(run_stmts, %{}, ctx.rets)

    # Tail calls drop stack frames, so record the line of each top-level statement
    # (once per statement — never inside loops or methods) for error reports.
    # (class definition marks only for classes under a program class: no others
    # show up in a program class's subclasses or have its inherited hooks)
    marked =
      Enum.flat_map(run_stmts, fn
        # (with its line: an inherited hook may ask where the class is defined,
        # Rails::Engine.inherited by caller_locations)
        %{"type" => "__class_mark", "name" => n} = st ->
          sup = ctx.classes[n] && ctx.classes[n].sup

          cond do
            sup == nil or not Map.has_key?(ctx.classes, sup) -> []
            is_integer(st["line"]) -> [%{"type" => "__q__", "line" => st["line"], "q" => quote(do: Process.put(:rubeam_line, unquote(st["line"])))}, st]
            true -> [st]
          end

        st ->
          [%{"type" => "__q__", "line" => st["line"], "q" => quote(do: Process.put(:rubeam_line, unquote(st["line"])))}, st]
      end)

    # Constant initializers run when first read if that comes before their
    # statement (`URI_PARSER = ::URI::RFC2396_PARSER` in a file loaded before
    # the uri shim's body ran): each is registered as a thunk up front
    writes = for %{"type" => "constant_write_node", "name" => c} <- run_stmts, do: c
    once = writes |> Enum.frequencies() |> Enum.filter(fn {_, n} -> n == 1 end) |> Enum.map(&elem(&1, 0)) |> MapSet.new()

    # (not one that uses the file's locals, also from a lambda: the thunk is in another
    # function, where they'd read as nil)
    {lazy, _} =
      Enum.flat_map_reduce(run_stmts, %{}, fn st, written ->
        f = is_integer(st["line"]) && div(st["line"], 1_000_000)

        lazy? =
          st["type"] == "constant_write_node" and MapSet.member?(once, st["name"]) and not Map.has_key?(ctx.const_lits, st["name"]) and
            not Locals.any?(st["value"]) and MapSet.disjoint?(Locals.free(st["value"]), Map.get(written, f, MapSet.new()))

        {if(lazy?, do: [st], else: []), Map.put(written, f, Locals.written(st, Map.get(written, f, MapSet.new())))}
      end)

    n = marked |> weight(0) |> top_modules()

    # {the module of the next function of the statement's file, how many each file has}
    part = fn kind, st, counts ->
      file = top_file(st)
      nth = div(Map.get(counts, {kind, file}, 0), @file_chunks)
      # (a file's constants are with its other code, when it's small)
      p = if n == 1, do: :main, else: {:top, :erlang.phash2(if(nth == 0, do: file, else: {file, nth}), n)}
      {p, Map.update(counts, {kind, file}, 1, &(&1 + 1))}
    end

    # the top-level code as a chain of functions of a bounded size: the
    # BEAM's validator is superlinear in a function's size, and all of a
    # big program's top level as one function took minutes to compile
    {chunks, _} =
      marked
      |> run_chunks(n > 1)
      |> Enum.map_reduce(%{}, fn chunk, counts ->
        {p, counts} = part.(:run, hd(chunk), counts)
        i = Map.get(counts, p, 0)
        {{p, :"run_#{i}", chunk}, Map.put(counts, p, i + 1)}
      end)

    {lazies, _} =
      lazy
      |> Enum.chunk_by(&if(n > 1, do: top_file(&1)))
      |> Enum.flat_map(&lazy_chunks/1)
      |> Enum.map_reduce(%{}, fn ws, counts ->
        {p, counts} = part.(:lazy, hd(ws), counts)
        i = Map.get(counts, p, 0)
        {{p, :"lazy_#{i}", ws}, Map.put(counts, p, i + 1)}
      end)

    parts = Enum.group_by(chunks, &elem(&1, 0), &{elem(&1, 1), elem(&1, 2)})
    lazy_parts = Enum.group_by(lazies, &elem(&1, 0), &{elem(&1, 1), elem(&1, 2)})

    %{types: types, lazy: Enum.map(lazy, & &1["name"]), parts: parts, lazy_parts: lazy_parts,
      order: Enum.map(lazies, &{elem(&1, 0), elem(&1, 1)}) ++ Enum.map(chunks, &{elem(&1, 0), elem(&1, 1)}),
      items: (Map.keys(parts) ++ Map.keys(lazy_parts)) |> Enum.uniq() |> Enum.reject(&(&1 == :main)) |> Enum.sort()}
  end

  # constants' values, as many to a function as are small enough together
  defp lazy_chunks(writes) do
    writes
    |> Enum.chunk_while({[], 0}, fn w, {ws, size} ->
      size = size + weight(w, 0)
      if size >= @chunk_weight or length(ws) + 1 == @lazy_chunk, do: {:cont, Enum.reverse([w | ws]), {[], 0}}, else: {:cont, {[w | ws], size}}
    end, fn {[], _} -> {:cont, nil}; {ws, _} -> {:cont, Enum.reverse(ws), nil} end)
  end

  # (a power of two: a program that grows a little keeps its division)
  defp top_modules(weight), do: Enum.find([1, 8, 16, 32], 64, &(weight <= &1 * @top_weight))

  defp top_file(%{"line" => l}) when is_integer(l), do: l |> RuBEAM.Loader.decode_line() |> elem(0)
  defp top_file(_), do: nil

  defp top_mod(:main, main), do: main
  defp top_mod({:top, n}, main), do: Module.concat(main, "Top__#{n}")

  # the functions of one part of the top-level code
  defp top_functions(item, top, ctx) do
    ctx = %{ctx | module: ctx.main, kind: :main}
    for c <- top.lazy, do: Process.put({:rubeam_flag, {:lazy_const, c}}, true)

    lazies =
      for {f, writes} <- Map.get(top.lazy_parts, item, []) do
        thunks =
          for %{"name" => c, "value" => v} = w <- writes do
            q = const_init(v, w["__lex"], %{ctx | types: %{}})
            quote(do: RT.const_lazy(unquote(ctx.main), unquote(c), fn -> unquote(q) end))
          end

        quote do
          def unquote(f)(rb_self) do
            rb_blk = nil
            _ = {rb_self, rb_blk}
            unquote_splicing(thunks)
            rb_self
          end
        end
      end

    vars0 = ctx.vars

    {defs, _} =
      top.parts
      |> Map.get(item, [])
      |> Enum.map_reduce(%{ctx | types: top.types, vecs: Map.get(ctx.vec_sets, :main, MapSet.new())}, fn {f, chunk}, ctx ->
        # (each a function of its own: none of the last one's variables)
        {q, ctx} = c_list(chunk, %{ctx | vars: vars0}, false)

        {quote do
           def unquote(f)(rb_self) do
             rb_blk = nil
             _ = {rb_self, rb_blk}
             unquote(q)
             rb_self
           end
         end, ctx}
      end)

    lazies ++ defs
  end

  defp top_module(item, top, ctx) do
    quote do
      defmodule unquote(top_mod(item, ctx.main)) do
        @moduledoc false
        unquote(env_ref(ctx.main))
        unquote_splicing(top_functions(item, top, ctx))
      end
    end
  end

  defp main_module(top, ctx) do
    functions = top_functions(:main, top, ctx)
    ctx = %{ctx | module: ctx.main, kind: :main}
    top_defs = Enum.flat_map(ctx.top, fn {m, d} -> method_defs(d, fname(m), ctx) end)

    calls =
      for {item, f} <- top.order do
        if item == :main,
          do: quote(do: rb_self = unquote(f)(rb_self)),
          else: quote(do: rb_self = unquote(top_mod(item, ctx.main)).unquote(f)(rb_self))
      end

    body = quote(do: (unquote_splicing(calls); nil))

    quote do
      defmodule unquote(ctx.main) do
        @moduledoc false
        unquote(env_ref(ctx.main))
        def __env__, do: env()
        # mutating methods: name -> positions of their inout args
        def __mut__, do: unquote(env_module(ctx.main)).__mut__()

        def run do
          # the program's definitions run in this process (see Class#subclasses)
          Process.put(:rubeam_booting, true)
          rb_self = unquote(Macro.escape(%Obj{class: "Object"}))
          rb_blk = nil
          _ = {rb_self, rb_blk}
          unquote(body)
        end

        unquote_splicing(functions)
        unquote_splicing(top_defs)

        unquote_splicing(
          for {m, _} <- ctx.top, Map.has_key?(ctx.mut, m) do
            quote do
              def unquote(plain(fname(m)))(s, a, k, b), do: elem(unquote(fname(m))(s, a, k, b), 0)
            end
          end
        )
      end
    end
  end

  # First definition of each class is compiled into a module; later ones are reopen errors.
  defp drop_first_class_defs([], _), do: []

  defp drop_first_class_defs([%{"type" => "class_node", "name" => n} = c | rest], seen) do
    if MapSet.member?(seen, n),
      do: [c | drop_first_class_defs(rest, seen)],
      else: drop_first_class_defs(rest, MapSet.put(seen, n))
  end

  defp drop_first_class_defs([s | rest], seen), do: [s | drop_first_class_defs(rest, seen)]

  # ===================================================================
  # Methods
  # ===================================================================

  # A library's method using a construct that isn't supported compiles to one that
  # raises NotImplementedError saying so when it's called: a program may never
  # call it. In the program's own code it's a compile error.
  defp method_defs(d, fun, ctx) do
    RuBEAM.Fresh.in_method(fn -> method_defs2(d, fun, ctx) end)
  rescue
    e in Unsupported ->
      if (d["__library"] == true or RuBEAM.Loader.library_line?(e.line || d["line"])) and d["__stub"] != true do
        what = RuBEAM.Loader.locate_lines(e.message)
        if System.get_env("RUBEAM_DEBUG"), do: IO.puts(:stderr, "[unsupported] #{ctx.class}##{d["name"]}: #{what}")
        l = d["line"]

        raise_node = %{"type" => "call_node", "name" => "raise", "receiver" => nil, "block" => nil, "line" => l,
          "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [
            %{"type" => "constant_read_node", "name" => "NotImplementedError", "line" => l},
            %{"type" => "string_node", "unescaped" => "#{d["name"]} isn't supported by RuBEAM: #{what}", "line" => l}]}}

        d
        |> Map.merge(%{"__stub" => true, "body" => %{"type" => "statements_node", "body" => [raise_node], "line" => l}})
        |> method_defs(fun, ctx)
      else
        reraise e, __STACKTRACE__
      end
  end

  # `return @x if defined?(@x); @x = …`, `@x = … if @x.nil?`: a method that asks whether
  # @x is there writes it as `@x ||= …` does (Holder.memo). Not a writer, nor a method
  # that says it changes something.
  defp mark_memos(%{"name" => name, "body" => body} = d) do
    asked = if String.ends_with?(name, ["=", "!"]), do: [], else: body |> asked_ivars([]) |> Enum.uniq()
    if asked == [], do: d, else: %{d | "body" => mark_memos(body, asked)}
  end

  defp mark_memos(l, asked) when is_list(l), do: Enum.map(l, &mark_memos(&1, asked))

  defp mark_memos(%{} = n, asked) do
    n = Map.new(n, fn {k, v} -> {k, if(is_map(v) or is_list(v), do: mark_memos(v, asked), else: v)} end)
    if n["type"] == "instance_variable_write_node" and n["name"] in asked and works_out?(n["value"], n["name"]), do: Map.put(n, "__memo", true), else: n
  end

  defp mark_memos(x, _), do: x

  # Not `@n = (@n || 0) + 1`, a change of what's there, nor `@done = true`, which says
  # that something was done.
  defp works_out?(%{"type" => t}, _) when t in ~w(true_node false_node integer_node), do: false
  defp works_out?(v, ivar), do: not reads_ivar?(v, ivar, String.trim_leading(ivar, "@"))

  defp reads_ivar?(l, ivar, reader) when is_list(l), do: Enum.any?(l, &reads_ivar?(&1, ivar, reader))
  defp reads_ivar?(%{"type" => "instance_variable_read_node", "name" => ivar}, ivar, _), do: true
  defp reads_ivar?(%{"type" => "call_node", "receiver" => nil, "name" => reader, "arguments" => nil}, _, reader), do: true
  defp reads_ivar?(%{} = n, ivar, reader), do: Enum.any?(n, fn {_, v} -> (is_map(v) or is_list(v)) and reads_ivar?(v, ivar, reader) end)
  defp reads_ivar?(_, _, _), do: false

  defp asked_ivars(l, acc) when is_list(l), do: Enum.reduce(l, acc, &asked_ivars/2)

  defp asked_ivars(%{} = n, acc) do
    asked =
      case n do
        %{"type" => "defined_node", "value" => v} -> v
        %{"type" => "call_node", "name" => "nil?", "receiver" => v} -> v
        %{"type" => "call_node", "name" => "instance_variable_defined?", "receiver" => nil, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => v}]}} -> %{"type" => "instance_variable_read_node", "name" => v}
        %{"type" => t, "predicate" => v} when t in ["if_node", "unless_node"] -> v
        %{"type" => "or_node", "left" => v} -> v
        _ -> nil
      end

    acc = if ivar = ivar_read_name(asked), do: [ivar | acc], else: acc
    Enum.reduce(n, acc, fn {_, v}, acc -> if is_map(v) or is_list(v), do: asked_ivars(v, acc), else: acc end)
  end

  defp asked_ivars(_, acc), do: acc

  defp ivar_read_name(%{"type" => "instance_variable_read_node", "name" => n}), do: n
  defp ivar_read_name(%{"type" => "parentheses_node", "body" => %{"body" => [n]}}), do: ivar_read_name(n)
  defp ivar_read_name(%{"type" => "call_node", "name" => "!", "receiver" => n}), do: ivar_read_name(n)
  defp ivar_read_name(_), do: nil

  # a holder's method that writes its state, though its caller needn't know (Mutation)
  defp holder_writer?(d, %{ityping: %{effects: %{writers: ws}}} = ctx), do: MapSet.member?(ws, RuBEAM.Mutation.def_key(d, ctx.class))
  defp holder_writer?(_, _), do: false

  defp method_defs2(d, fun, ctx) do
    # a method copied from a module (include/extend) resolves constants where it was written
    ctx = if d["__lex"], do: %{ctx | lex: d["__lex"]}, else: ctx
    name = d["name"]
    ps = RuBEAM.Interpreter.params(d["parameters"])
    sig = Types.parse_sig(d["signature"])
    {arg_types, ret_type, raw} = sig || {[], :any, nil}

    param_types =
      ps.req
      |> Enum.zip(arg_types ++ List.duplicate(:any, length(ps.req)))
      |> Map.new(fn {p, t} -> {p, Types.scalar(t)} end)

    {d, shares?} = if ctx.kind == :instance, do: share_self(d, ctx), else: {d, false}
    d = if ctx.kind == :instance and not ctx.init? and RuBEAM.Holder.mode(), do: mark_memos(d), else: d
    body_stmts = body_list(d["body"])
    types = Types.infer(body_stmts, param_types, ctx.rets)
    all_params = ps.req ++ Enum.map(ps.opt, &elem(&1, 0)) ++ List.wrap(ps.rest) ++ Enum.map(ps.kw, &elem(&1, 0)) ++ List.wrap(ps.kwrest) ++ List.wrap(ps.block)

    tag = RuBEAM.Fresh.tag("ret")
    minfo = if ctx.init?, do: nil, else: Map.get(ctx.mut, name)

    # mutating convention: return {value, self, [inout params]}
    reassigned = if minfo, do: RuBEAM.Mutation.reassigned(d["body"]), else: MapSet.new()

    mconv =
      if minfo do
        positional = ps.req ++ Enum.map(ps.opt, &elem(&1, 0))
        posts = if ps.posts > 0 and not ps.open?, do: d["parameters"]["__posts"] || [], else: []
        as_left = fn p -> if is_binary(p) and not MapSet.member?(reassigned, p), do: v(p), else: :__rubeam_undef__ end
        # an argument that went into `*rest` (`update(*hashes)` sharing the
        # name of a mutating `update(h)`) comes back as passed
        Enum.map(minfo.inout, fn i ->
          case {Enum.at(positional, i), ps.rest} do
            _ when posts != [] and i >= length(ps.req) ->
              quote(do: RT.post_out(rb_args, rb_kw, unquote(ps.kw != [] or ps.kwrest != nil), unquote(i), unquote(length(ps.req)),
                unquote(Enum.map(ps.opt, &as_left.(elem(&1, 0)))), unquote(Enum.map(posts, as_left))))
            # (`rest` as bound: the method may have changed its *args)
            {nil, r} when r != nil -> quote(do: Enum.at(rest, unquote(i - length(positional))))
            # a parameter the method reassigns (another class's method of this
            # name changes its argument; `attributes = builder.build(attributes)`
            # here): the caller's object is the one passed, not the local's last value
            {p, _} when is_binary(p) -> if MapSet.member?(reassigned, p), do: in_var(p), else: v(p)
            {nil, _} -> nil
          end
        end)
      end

    in_binds =
      for i <- if(minfo, do: minfo.inout, else: []), p = Enum.at(ps.req ++ Enum.map(ps.opt, &elem(&1, 0)), i),
          is_binary(p) and MapSet.member?(reassigned, p),
          do: quote(do: unquote(in_var(p)) = unquote(v(p)))

    mctx = %{
      ctx
      | method: name,
        def_key: {d["line"], d["name"]},
        mut?: ctx.kind == :instance and ((minfo != nil and minfo.self) or holder_writer?(d, ctx)),
        mconv: mconv,
        ret_tag: tag,
        ret_self: false,
        ret_init: ctx.init?,
        quiet: not reads_match?(d["body"]),
        vars: MapSet.new(all_params),
        captured: MapSet.new(),
        types: Map.merge(Map.new(all_params, &{&1, :any}), types),
        loop: nil,
        in_block: false,
        vecs: Map.get(ctx.vec_sets, vec_key(ctx, name)) || vec_candidates(body_stmts)
    }

    {body, _} =
      case d["body"] do
        # initialize returns the object: end the body with `self`, so a trailing
        # `if` is a statement whose ivar writes reach it (not a tail expression)
        %{"type" => "statements_node"} when ctx.init? ->
          c_list(body_stmts ++ [%{"type" => "self_node", "line" => d["line"]}], mctx, :method)

        # mutating methods: each tail leaf builds {value, self, outs} itself (:mut)
        %{"type" => "statements_node"} -> c_list(body_stmts, mctx, if(mconv, do: :mut, else: :method))
        nil -> {if(mconv, do: quote(do: {nil, rb_self, unquote(mconv)}), else: nil), mctx}
        other -> if(mconv, do: c_tail(other, mctx, :mut), else: c(other, mctx))
      end

    body = if RuBEAM.Holder.mode(), do: merge_ivar_puts(body), else: body
    body = const_hash_reads(body)

    # Array parameters indexed in a loop: convert once on entry (one O(n) pass,
    # which the loop pays anyway) so every a[i] in the loop is O(log n).
    entry = Map.get(ctx.vec_entry, vec_key(ctx, name)) || mctx.vecs
    vec_params = Enum.filter(all_params, &MapSet.member?(entry, &1))
    body = block(in_binds ++ Enum.map(vec_params, &quote(do: unquote(v(&1)) = RT.to_vec(unquote(v(&1))))) ++ [body])

    # (statements end with self already, in each branch an early return makes:
    # self as it was before the branches would lose what they set)
    body = if ctx.init? and not match?(%{"type" => "statements_node"}, d["body"]), do: block([body, self_var()]), else: body
    body = if shares?, do: block([quote(do: unquote(sbox()) = RT.take_sbox(rb_self)), body]), else: body

    # $~ / $1 are frame-local in Ruby: a method that can match restores its
    # caller's last match on exit. Methods without regexp code pay nothing, nor
    # do those that never ask for the match and have only matches that then
    # leave no trace (quiet_match).
    body =
      if may_match?(d["body"]) and not (mctx.quiet and leaves_match?(d["body"], mctx) == false) do
        saved = tmp()
        # (one that asks has none until it matches: `if Regexp.last_match` in
        # ActionView's Tags::Base isn't about its caller's)
        body = if mctx.quiet, do: body, else: block([quote(do: RuBEAM.Regexp.restore(nil)), body])

        quote do
          unquote(saved) = RuBEAM.Regexp.last()

          try do
            unquote(body)
          after
            RuBEAM.Regexp.restore(unquote(saved))
          end
        end
      else
        body
      end

    body =
      if flag?(tag) do
        quote do
          try do
            unquote(body)
          catch
            :throw, {:rb_ret, unquote(tag), v} -> v
          end
        end
      else
        body
      end

    subs = &subclasses(ctx, &1)

    body =
      if ret_type != :any and not ctx.init? and mconv == nil do
        r = tmp()

        quote do
          unquote(r) = unquote(body)

          if unquote(Types.guard(ret_type, r, subs)),
            do: unquote(r),
            else: RT.return_type_error(unquote(name), unquote(raw), unquote(r))
        end
      else
        body
      end

    blk_bind = if ps.block, do: [quote(do: unquote(v(ps.block)) = rb_blk)], else: []
    prelude = [quote(do: _ = {rb_self, rb_blk})] ++ blk_bind

    simple = ps.opt == [] and ps.rest == nil and (ps.kw == [] and ps.kwrest == nil)

    if simple do
      args_pat = Enum.map(ps.req, &v/1)
      n = length(ps.req)

      guard =
        if sig do
          arg_types
          |> Enum.zip(args_pat)
          |> Enum.map(fn {t, q} -> Types.guard(t, q, subs) end)
          |> Enum.reject(&(&1 == true))
          |> Enum.reduce(nil, fn g, acc -> if acc, do: quote(do: unquote(acc) and unquote(g)), else: g end)
        end

      # Positional entry point: static call sites with a matching argument count
      # call pfun(self, a1..an, blk) directly — no argument list to build and match.
      pfun = pos(fun)

      pos_clause =
        mk_def(pfun, [self_var()] ++ args_pat ++ [blk_var()], guard,
          block(prelude ++ [quote(do: rb_kw = nil), quote(do: rb_args = unquote(args_pat)), quote(do: _ = {rb_args, rb_kw}), body]))

      under = Enum.map(1..max(n, 1)//1, &Macro.var(:"a#{&1}", nil)) |> Enum.take(n)

      pos_type_clause =
        if guard do
          [
            quote do
              def unquote(pfun)(_, unquote_splicing(under), _), do: RT.type_error(unquote(name), unquote(raw), unquote(under))
            end
          ]
        else
          []
        end

      main_clause =
        quote do
          def unquote(fun)(s, unquote(under), nil, b), do: unquote(pfun)(s, unquote_splicing(under), b)
        end

      kw_clause =
        quote do
          def unquote(fun)(s, a, kw, b) when kw != nil, do: unquote(fun)(s, a ++ [RT.kw_hash(kw)], nil, b)
        end

      arity_clause =
        quote do
          def unquote(fun)(_, args, _, _), do: RT.arity_error(unquote(name), length(args), unquote("#{n}"))
        end

      [pos_clause] ++ pos_type_clause ++ [main_clause, kw_clause, arity_clause]
    else
      cond do
        ps.rest == nil and (ps.kw == [] and ps.kwrest == nil) and sig == nil ->
          optional_def(d, fun, ps, mctx, prelude, body)

        kw_entry?(d) ->
          general_def(d, fun, ps, sig, mctx, prelude, body, subs) ++ [kw_def(fun, ps, mctx, prelude, body)]

        true ->
          general_def(d, fun, ps, sig, mctx, prelude, body, subs)
      end
    end
  end

  # A method called on self with a block that changes self (`with_transaction {
  # @saved = true }`): the method's self and the block's are one object in two
  # variables. The caller keeps the block's in a box (see with_break) and tells
  # the method which (`:rubeam_sbox`); the method stores its self there before
  # each use of the block and takes the block's back after it. This marks the
  # calls and uses; `Mutation` found the names.
  defp share_self(d, ctx) do
    b = RuBEAM.Mutation.block_param(d)
    shares? = not ctx.init? and match?(%{blk: true}, ctx.mut[d["name"]]) and RuBEAM.Mutation.uses_block?(d["body"], b)
    {Map.update!(d, "body", &mark_shared(&1, {d["name"], b, shares?}, ctx)), shares?}
  end

  defp mark_shared(%{"type" => t} = n, _, _) when t in ~w(def_node class_node module_node singleton_class_node), do: n

  defp mark_shared(%{"type" => _} = n, {m, b, shares?} = how, ctx) do
    name = RuBEAM.Mutation.self_call_name(n, m)
    n = Map.new(n, fn {k, v} -> {k, mark_shared(v, how, ctx)} end)

    cond do
      name != nil and match?(%{"type" => "block_node"}, n["block"]) and match?(%{blk: true}, ctx.mut[name]) ->
        put_in(n, ["block", "__self_call"], true)

      shares? and RuBEAM.Mutation.own_block_use?(n, b) ->
        Map.put(n, "__sync", %{self_call: name != nil and match?(%{self: true}, ctx.mut[name]), pass: name != nil})

      true ->
        n
    end
  end

  defp mark_shared(l, how, ctx) when is_list(l), do: Enum.map(l, &mark_shared(&1, how, ctx))
  defp mark_shared(x, _, _), do: x

  defp sbox, do: Macro.var(:rb_sbox, nil)

  # `q`, which runs the method's own block, with self in step with the block's
  defp synced(q, sync, ctx) do
    r = tmp()
    rebind? = (ctx.mut? or ctx.init?) and not (ctx.in_block and not ctx.self_boxed)

    back =
      cond do
        # a call on self returns the newer self (it's in step itself)
        sync.self_call -> []
        rebind? -> [quote(do: rb_self = RT.sbox_in(unquote(sbox()), rb_self))]
        true -> []
      end

    block([quote(do: RT.sbox_out(unquote(sbox()), rb_self, unquote(sync.pass))), quote(do: unquote(r) = unquote(q))] ++ back ++ [r])
  end

  # Optional positional params (`def f(a, b = nil)`): one clause per arity fills in
  # the missing defaults (in order; they may use earlier params) and calls a single
  # all-positional function — no runtime argument binding.
  defp optional_def(d, fun, ps, mctx, prelude, body) do
    name = d["name"]
    nreq = length(ps.req)
    opt_names = Enum.map(ps.opt, &elem(&1, 0))
    all = ps.req ++ opt_names
    ofun = String.to_atom("o" <> Atom.to_string(fun))

    core =
      mk_def(ofun, [self_var()] ++ Enum.map(all, &v/1) ++ [blk_var()], nil,
        block(prelude ++ [quote(do: rb_kw = nil), quote(do: rb_args = unquote(Enum.map(all, &v/1))), quote(do: _ = {rb_args, rb_kw}), body]))

    arity_clauses =
      for k <- 0..length(ps.opt) do
        given = Enum.take(all, nreq + k)

        {defaults, _} =
          ps.opt
          |> Enum.drop(k)
          |> Enum.map_reduce(mctx, fn {pn, default}, ctx ->
            {dq, ctx} = c(default, ctx)
            {quote(do: unquote(v(pn)) = unquote(dq)), ctx}
          end)

        gv = Enum.map(given, &v/1)

        # positional entry point per arity (static call sites use it directly)
        quote do
          def unquote(pos(fun))(rb_self, unquote_splicing(gv), rb_blk) do
            _ = {rb_self, rb_blk}
            unquote_splicing(defaults)
            unquote(ofun)(rb_self, unquote_splicing(Enum.map(all, &v/1)), rb_blk)
          end

          def unquote(fun)(s, unquote(gv), nil, b), do: unquote(pos(fun))(s, unquote_splicing(gv), b)
        end
      end

    kw_clause =
      quote do
        def unquote(fun)(s, a, kw, b) when kw != nil, do: unquote(fun)(s, a ++ [RT.kw_hash(kw)], nil, b)
      end

    arity_clause =
      quote do
        def unquote(fun)(_, args, _, _), do: RT.arity_error(unquote(name), length(args), unquote("#{nreq}..#{length(all)}"))
      end

    [core] ++ arity_clauses ++ [kw_clause, arity_clause]
  end

  # The keyword entry: krb_x(self, required…, keywords in the parameters'
  # order…, blk), which a call site with literal keywords calls (target_call)
  # instead of building a keyword list for RT.bind to take apart (~130 ns)
  defp kw_def(fun, ps, mctx, prelude, body) do
    req = Enum.map(ps.req, &v/1)
    ins = Enum.map(ps.kw, fn _ -> tmp() end)

    kws =
      Enum.zip_with(ps.kw, ins, fn {k, default}, t ->
        missing =
          if default == :required,
            do: quote(do: RT.missing_kw(unquote(k))),
            else: elem(c(default, mctx), 0)

        quote do
          unquote(v(k)) =
            case unquote(t) do
              :__rubeam_nokw__ -> unquote(missing)
              x -> x
            end
        end
      end)

    mk_def(kfun(fun), [self_var()] ++ req ++ ins ++ [blk_var()], nil,
      block(prelude ++ [quote(do: rb_kw = nil), quote(do: rb_args = unquote(req)), quote(do: _ = {rb_args, rb_kw})] ++ kws ++ [body]))
  end

  defp general_def(d, fun, ps, sig, mctx, prelude, body, subs) do
    name = d["name"]
    nreq = length(ps.req)
    nopt = length(ps.opt)
    opt_tmps = Enum.map(ps.opt, fn _ -> tmp() end)

    kw? = ps.kw != [] or ps.kwrest != nil
    bound = Enum.map(ps.req, &v/1) ++ opt_tmps
    tuple = fn xs, rest, kwp -> {:{}, [], xs ++ [rest, kwp]} end

    # The counts of arguments it can be given, as patterns here; RT.bind raises for the others, and makes the Hash that
    # keywords are to a method that takes none. (As ZRuby's builtins have a body for each count of arguments: a bind
    # was 60-150 ns a call, more than most of these methods)
    shapes =
      for k <- if(ps.posts > 0, do: [], else: nopt..0//-1) do
        given = for(_ <- 1..(nreq + k)//1, do: tmp())
        rest = tmp()
        unset = List.duplicate(:__rubeam_undef__, nopt - k)
        kwp = if kw?, do: quote(do: if(rb_kw == nil, do: [], else: rb_kw)), else: []
        open? = ps.rest != nil and k == nopt

        pattern = cond do
          not open? -> given
          given == [] -> rest
          true -> {:|, [], [List.last(given), rest]} |> then(&(Enum.drop(given, -1) ++ [&1]))
        end

        value = tuple.(given ++ unset, if(open?, do: rest, else: []), kwp)
        hd(if(kw?, do: quote(do: (unquote(pattern) -> unquote(value))), else: quote(do: (unquote(pattern) when rb_kw == nil -> unquote(value)))))
      end

    general =
      if ps.posts > 0,
        do: quote(do: RT.bind_posts(unquote(name), rb_args, rb_kw, unquote(nreq), unquote(nopt), unquote(ps.posts), unquote(ps.open?), unquote(kw?))),
        else: quote(do: RT.bind(unquote(name), rb_args, rb_kw, unquote(nreq), unquote(nopt), unquote(ps.rest != nil), unquote(kw?)))

    bind = [
      quote do
        unquote(tuple.(bound, quote(do: rest), quote(do: kwp))) =
          case rb_args do
            unquote(
              shapes ++
                quote do
                  _ ->
                    {fixed, rest, kwp} = unquote(general)
                    unquote(bound) = fixed
                    unquote(tuple.(bound, quote(do: rest), quote(do: kwp)))
                end
            )
          end

        _ = {rest, kwp}
      end
    ]

    # defaults are evaluated in order and may refer to earlier params
    {opts, _} =
      Enum.zip(ps.opt, opt_tmps)
      |> Enum.map_reduce(mctx, fn {{pn, default}, t}, ctx ->
        {dq, ctx} = c(default, ctx)

        {quote do
           unquote(v(pn)) =
             case unquote(t) do
               :__rubeam_undef__ -> unquote(dq)
               x -> x
             end
         end, ctx}
      end)

    rest = if ps.rest, do: [quote(do: unquote(v(ps.rest)) = rest)], else: []
    kw_known = Enum.map(ps.kw, &elem(&1, 0))
    kw_check =
      cond do
        ps.kwrest != nil -> [quote(do: unquote(v(ps.kwrest)) = if(kwp == [], do: {:hash, []}, else: RT.kw_rest(kwp, unquote(kw_known))))]
        ps.kw != [] -> [quote(do: if(kwp != [], do: RT.check_kw(kwp, unquote(kw_known))))]
        true -> []
      end

    kws =
      Enum.map(ps.kw, fn {k, default} ->
        missing =
          if default == :required,
            do: quote(do: RT.missing_kw(unquote(k))),
            else: elem(c(default, mctx), 0)

        quote do
          unquote(v(k)) =
            case if(kwp == [], do: :error, else: RT.kwget(kwp, unquote(k))) do
              {:ok, x} -> x
              :error -> unquote(missing)
            end
        end
      end)

    checks =
      case sig do
        {arg_types, _, raw} ->
          arg_types
          |> Enum.zip(ps.req)
          |> Enum.map(fn {t, p} ->
            quote do
              unless unquote(Types.guard(t, v(p), subs)),
                do: RT.type_error(unquote(name), unquote(raw), [unquote(v(p))])
            end
          end)

        nil ->
          []
      end

    [mk_def(fun, [self_var(), quote(do: rb_args), quote(do: rb_kw), blk_var()], nil,
       block(prelude ++ bind ++ opts ++ rest ++ kw_check ++ kws ++ checks ++ [body]))]
  end

  @match_calls ~w(=~ !~ match match? gsub gsub! sub sub! scan)
  @match_nodes ~w(regular_expression_node interpolated_regular_expression_node numbered_reference_read_node back_reference_read_node)
  defp may_match?(%{"type" => t}) when t in @match_nodes, do: true
  defp may_match?(%{"type" => "global_variable_read_node", "name" => "$~"}), do: true
  defp may_match?(%{"type" => "call_node", "name" => n}) when n in @match_calls, do: true
  defp may_match?(%{"type" => t}) when t in ~w(def_node class_node module_node), do: false
  defp may_match?(%{} = node), do: node |> Types.children() |> Enum.any?(&may_match?/1)
  defp may_match?(_), do: false

  # does the method's text ask for the last match? (`Regexp.last_match` is `$~`
  # by now; no other code can see a method's own)
  defp reads_match?(%{"type" => t}) when t in ["numbered_reference_read_node", "back_reference_read_node"], do: true
  defp reads_match?(%{"type" => "global_variable_read_node", "name" => "$~"}), do: true
  defp reads_match?(%{"type" => t}) when t in ~w(def_node class_node module_node), do: false
  defp reads_match?(%{} = node), do: node |> Types.children() |> Enum.any?(&reads_match?/1)
  defp reads_match?(_), do: false

  # In a quiet method, could something still set the last match, for the caller to
  # find? Any regexp that isn't an operand of a quiet_match, and the calls that
  # match with one held in a constant.
  @re_nodes ~w(regular_expression_node interpolated_regular_expression_node)
  @const_nodes ~w(constant_read_node constant_path_node)
  defp leaves_match?(%{"type" => "call_node", "name" => n} = c, ctx) do
    args = (c["arguments"] && c["arguments"]["arguments"]) || []

    cond do
      quiet_match(c, ctx) != nil or n == "match?" ->
        Enum.any?([c["receiver"] | args], &(&1 != nil and &1["type"] != "regular_expression_node" and leaves_match?(&1, ctx)))

      n in @match_calls -> true
      Enum.any?(args, &(&1["type"] in @const_nodes and pattern_name?(&1))) -> true
      n == "===" and pattern_name?(c["receiver"]) -> true
      true -> c |> Types.children() |> Enum.any?(&leaves_match?(&1, ctx))
    end
  end

  defp leaves_match?(%{"type" => "when_node", "conditions" => conds} = w, ctx) do
    Enum.any?(conds, &(&1["type"] != "regular_expression_node" and (&1["type"] == "splat_node" or pattern_name?(&1) or leaves_match?(&1, ctx)))) or
      leaves_match?(w["statements"], ctx)
  end

  defp leaves_match?(%{"type" => t}, _) when t in @re_nodes, do: true
  defp leaves_match?(%{"type" => t}, _) when t in ~w(def_node class_node module_node), do: false
  defp leaves_match?(%{} = node, ctx), do: node |> Types.children() |> Enum.any?(&leaves_match?(&1, ctx))
  defp leaves_match?(_, _), do: false

  # a constant that may hold a regexp: not a class's name
  defp pattern_name?(%{"type" => t, "name" => n}) when t in @const_nodes and is_binary(n), do: n == String.upcase(n)
  defp pattern_name?(_), do: false

  # A match against a regexp literal whose match data nobody can ask for:
  # {:receiver | :argument, the other operand}, or nil. (=~, === and match of
  # String and Regexp are sealed.)
  defp quiet_match(%{"type" => "call_node", "name" => n, "block" => nil, "receiver" => %{} = r, "arguments" => %{"arguments" => [%{} = a]}} = c, %{quiet: true} = ctx)
       when n in ["=~", "!~", "===", "match"] do
    cond do
      c["safe_navigation"] == true or a["type"] in ["splat_node", "keyword_hash_node", "block_argument_node"] -> nil
      r["type"] == "regular_expression_node" -> {:receiver, a}
      # (an object's own method of the name may change it: the ordinary call)
      a["type"] == "regular_expression_node" and n != "===" and not Map.has_key?(ctx.mut, n) -> {:argument, r}
      true -> nil
    end
  end

  defp quiet_match(_, _), do: nil

  # an operand that isn't a String takes the ordinary call, its match undone after
  defp c_quiet(%{"name" => n} = c, side, test?, ctx) do
    [arg] = c["arguments"]["arguments"]
    {rq, ctx} = c(c["receiver"], ctx)
    {aq, ctx} = c(arg, ctx)
    {re, x} = if side == :receiver, do: {rq, aq}, else: {aq, rq}
    s = tmp()
    {recv, last} = if side == :receiver, do: {re, s}, else: {s, re}

    found =
      case n do
        "match" -> quote(do: RuBEAM.Regexp.match(unquote(re), unquote(s)))
        "!~" -> quote(do: not RuBEAM.Regexp.match_p(unquote(re), unquote(s), nil))
        "=~" when not test? -> quote(do: RuBEAM.Regexp.index(unquote(re), unquote(s)))
        _ -> quote(do: RuBEAM.Regexp.match_p(unquote(re), unquote(s), nil))
      end

    {quote do
       case unquote(x) do
         unquote(s) when is_binary(unquote(s)) -> unquote(found)
         unquote(s) -> RuBEAM.Regexp.quietly(fn -> RT.call(env(), unquote(recv), unquote(n), [unquote(last)], nil, nil) end)
       end
     end, ctx}
  end

  # a condition: of a quiet `s =~ /x/` only whether it matched, not where
  defp c_pred(%{"type" => "call_node", "name" => "=~"} = n, ctx) do
    case quiet_match(n, ctx) do
      {side, _} -> c_quiet(n, side, true, ctx)
      nil -> c(n, ctx)
    end
  end

  defp c_pred(%{"type" => "parentheses_node", "body" => %{"type" => "statements_node", "body" => [n]}}, ctx), do: c_pred(n, ctx)
  defp c_pred(n, ctx), do: c(n, ctx)

  defp mk_def(name, args, guard, body) do
    head = {name, [], args}
    head = if guard, do: {:when, [], [head, guard]}, else: head
    {:def, [], [head, [do: body]]}
  end

  # ===================================================================
  # Helpers
  # ===================================================================

  # a parameter's value as the method received it
  defp in_var(name), do: Macro.var(String.to_atom("rb_in_" <> name), nil)

  defp v("__self__"), do: self_var()
  # (`__arg12`, what the compiler added: named by the method, see Fresh; an
  # initialize's `__iv@name` is one name for all already)
  defp v("__iv@" <> _ = name), do: Macro.var(String.to_atom("r_" <> name), nil)
  defp v("__" <> _ = name), do: Macro.var(String.to_atom("r_" <> RuBEAM.Fresh.hidden(name)), nil)
  defp v(name), do: Macro.var(String.to_atom("r_" <> name), nil)
  defp self_var, do: Macro.var(:rb_self, nil)
  defp blk_var, do: Macro.var(:rb_blk, nil)
  # (Macro.unique_var numbers its variables from the VM, differently each time)
  defp tmp, do: Macro.var(:"t#{RuBEAM.Fresh.local()}", nil)

  defp tup([a, b]), do: {a, b}
  defp tup(list), do: {:{}, [], list}

  # RT.unvec without the call for what it hands back as it is (nearly every
  # argument a mutating call returns): `var` is a variable
  defp unvec_q(var) do
    quote do
      case unquote(var) do
        {:vt, _} -> RT.unvec(unquote(var))
        {:pv, _, _, _} -> RT.unvec(unquote(var))
        _ -> unquote(var)
      end
    end
  end

  defp block([x]), do: x
  defp block(list), do: {:__block__, [], list}

  # A run of ivar writes of plain values (`@a = a; @b = nil; @c = []`, as an
  # initialize has) writes the object's state once instead of once each: a
  # holder's state is read and stored back in the process dictionary per write.
  # Only values that can't see the writes are gathered (literals, variables
  # other than self, and values sees_self? clears, as `@t = now`), so
  # deferring them changes nothing.
  defp merge_ivar_puts(q) do
    Macro.prewalk(q, fn
      {:__block__, m, stmts} -> {:__block__, m, merge_puts(stmts)}
      x -> x
    end)
  end

  defp merge_puts(stmts) do
    case Enum.split_while(stmts, &(ivar_put_stmt(&1) == nil)) do
      {before, []} ->
        before

      {before, rest} ->
        {run, rest} = Enum.split_while(rest, &(ivar_put_stmt(&1) != nil))

        if length(run) < 2 do
          before ++ run ++ merge_puts(rest)
        else
          puts = Enum.map(run, &ivar_put_stmt/1)
          binds = for {t, val, _} <- puts, do: quote(do: unquote(t) = unquote(val))
          # (as a map written out: one of literals alone is made once, not each time)
          kvs = puts |> Map.new(fn {t, val, key} -> {key, if(literal_q?(val), do: val, else: t)} end) |> Enum.sort()
          {last, _, _} = List.last(puts)

          before ++ binds ++ [quote(do: rb_self = RuBEAM.Holder.put_many(rb_self, unquote({:%{}, [], kvs}))), last] ++ merge_puts(rest)
        end
    end
  end

  defp literal_q?(v), do: is_atom(v) or is_number(v) or is_binary(v) or v == [] or match?({a, b} when is_atom(a) and (b == [] or is_binary(b)), v)

  # A sealed read of a Hash read from a constant (directly, or through a
  # temporary: their names are the class's own) goes through RT.const_hash,
  # which uses the constant's map: core_read covers `CONST[k]` only where the
  # receiver's type isn't known.
  @const_hash_reads [:"[]", :fetch, :key?, :has_key?, :include?, :member?]
  defp const_hash_reads(q) do
    {_, consts} =
      Macro.prewalk(q, %{}, fn
        {:=, _, [{t, _, c}, {{:., _, [{:__aliases__, _, [:RT]}, :const_get]}, _, [mq, nq]}]} = x, acc when is_atom(t) and is_atom(c) and is_binary(nq) ->
          # (a temporary, `t5`: a Ruby local may be bound to something else later)
          if Atom.to_string(t) =~ ~r/\At\d/, do: {x, Map.put(acc, t, {mq, nq})}, else: {x, acc}

        x, acc ->
          {x, acc}
      end)

    source = fn
      {{:., _, [{:__aliases__, _, [:RT]}, :const_get]}, _, [mq, nq]} when is_binary(nq) -> {mq, nq}
      {t, _, c} when is_atom(t) and is_atom(c) -> consts[t]
      _ -> nil
    end

    Macro.prewalk(q, fn
      {{:., m1, [{:__aliases__, _, [:RT]} = rt, :core_call]}, m2, [r, ma, nm, args, nil, envq]} = x when ma in @const_hash_reads and is_list(args) ->
        case source.(r) do
          {mq, nq} -> {{:., m1, [rt, :const_hash]}, m2, [mq, nq, r, ma, nm, args, envq]}
          nil -> x
        end

      x ->
        x
    end)
    |> Macro.prewalk(fn
      # (last: what comes before knows a constant's read by its name)
      {{:., m1, [{:__aliases__, _, [:RT]} = rt, :const_get]}, m2, [mq, nq]} when is_binary(nq) ->
        {{:., m1, [rt, :const_at]}, m2, [mq, String.to_atom(nq)]}

      x ->
        x
    end)
  end

  # {t, value, key} for `(t = value; rb_self = RuBEAM.Holder.put(rb_self, key, t); t)`
  defp ivar_put_stmt(
         {:__block__, _,
          [
            {:=, _, [{t, tm, c} = tv, val]},
            {:=, _, [{:rb_self, _, _}, {{:., _, [{:__aliases__, _, [:RuBEAM, :Holder]}, :put]}, _, [{:rb_self, _, _}, key, {t, _, c}]}]},
            {t, _, c}
          ]}
       )
       when is_atom(t) and is_atom(c) and is_atom(key) do
    if plain_value?(val) or tm[:blind] == true, do: {tv, val, key}
  end

  defp ivar_put_stmt(_), do: nil

  defp plain_value?({:rb_self, _, _}), do: false
  defp plain_value?({name, _, c}) when is_atom(name) and is_atom(c), do: true
  defp plain_value?(x) when is_atom(x) or is_number(x) or is_binary(x), do: true
  defp plain_value?(l) when is_list(l), do: Enum.all?(l, &plain_value?/1)
  defp plain_value?({a, b}), do: plain_value?(a) and plain_value?(b)
  defp plain_value?(_), do: false

  defp flag(tag), do: Process.put({:rubeam_flag, tag}, true)
  defp flag?(tag), do: Process.get({:rubeam_flag, tag}, false)

  # Give every not-yet-annotated node the statement's line. Subtrees produced by
  # nested c/2 calls already carry their own (more precise) line, so stop there.
  defp annotate(q, line) when is_integer(line), do: ann(q, line)
  defp annotate(q, _), do: q

  # Error sites pin their exact line (cold path only): tail calls drop stack frames.
  @raising ~w(ivar_error block_ivar_error captured_error temp_mutation_error raise_error)a
  defp ann({{:., _, [{:__aliases__, _, [:RT]}, f]}, meta, args} = q, line)
       when f in @raising or (f == :kernel and is_list(args)) do
    raising? = f in @raising or match?([_, n | _] when n in ["raise", "fail"], args)

    cond do
      Keyword.has_key?(meta, :line) -> q
      raising? -> {:__block__, [], [quote(do: Process.put(:rubeam_err_line, unquote(line))), {elem(q, 0), [line: line] ++ meta, ann(args, line)}]}
      true -> {elem(q, 0), [line: line] ++ meta, ann(args, line)}
    end
  end

  defp ann({a, meta, args} = q, line) when is_list(meta) do
    if Keyword.has_key?(meta, :line) do
      q
    else
      a = if is_tuple(a), do: ann(a, line), else: a
      args = if is_list(args), do: Enum.map(args, &ann(&1, line)), else: args
      {a, [line: line] ++ meta, args}
    end
  end

  defp ann({l, r}, line), do: {ann(l, line), ann(r, line)}
  defp ann(list, line) when is_list(list), do: Enum.map(list, &ann(&1, line))
  defp ann(q, _), do: q

  defp mutator?(name) do
    name in @mutators or RuBEAM.MethodTables.core_bang?(name) or RuBEAM.Mutation.undefined_bang?(name) or
      (String.ends_with?(name, "=") and name not in @not_setters)
  end

  defp ty(node, ctx) do
    case node do
      %{"type" => "local_variable_read_node", "name" => n} ->
        if MapSet.member?(ctx.vars, n), do: Map.get(ctx.types, n, :any), else: :any

      _ ->
        Types.ty(node, ctx.types, ctx.rets)
    end
  end

  # Locals assigned inside a node (not descending into nested scopes).
  defp assigned(nil), do: MapSet.new()

  # Iterator blocks may compile to loops that rebind outer locals (see c_iter).
  defp assigned(%{"type" => "call_node", "name" => n, "block" => %{"type" => "block_node", "body" => body}} = node)
       when n in ["times", "upto", "downto", "each", "each_with_index", "each_char", "each_index", "reverse_each", "each_key", "each_value", "each_pair"],
       do: node["block"]["own"] |> List.wrap() |> MapSet.new() |> then(&MapSet.difference(assigned(body), &1)) |> MapSet.union(assigned_children(Map.delete(node, "block"))) |> loop_receiver(node)

  # `proc { x = 1 }`: made here, run elsewhere, as a lambda
  defp assigned(%{"type" => "call_node", "name" => n, "receiver" => r, "block" => %{"type" => "block_node"}} = node)
       when (n in ["proc", "lambda"] and r == nil) or (n == "new" and is_map(r) and :erlang.map_get("type", r) == "constant_read_node" and :erlang.map_get("name", r) == "Proc"),
       do: assigned_children(Map.delete(node, "block"))

  # a block's writes to outer variables come back after the call (boxed; see with_break)
  defp assigned(%{"__sync" => %{}} = n), do: MapSet.put(assigned(Map.delete(n, "__sync")), "__self__")

  defp assigned(%{"type" => "block_node"} = b) do
    ps = RuBEAM.Interpreter.params(b["parameters"])
    own = MapSet.new(ps.req ++ List.wrap(ps.rest) ++ destructured_names(b["parameters"]) ++ (b["own"] || []))
    MapSet.difference(assigned(b["body"]), own)
  end

  defp assigned(%{"type" => t}) when t in ~w(def_node class_node module_node lambda_node), do: MapSet.new()

  # `yield x`: the block may change x (see the yield_node compilation)
  defp assigned(%{"type" => "yield_node", "arguments" => %{"arguments" => args}} = node) do
    for %{"type" => t} = a <- args, t in ["local_variable_read_node", "instance_variable_read_node", "self_node"], into: assigned_children(node),
      do: if(t == "local_variable_read_node", do: a["name"], else: "__self__")
  end

  defp assigned(%{"type" => t, "name" => n} = node)
       when t in ~w(local_variable_write_node local_variable_operator_write_node local_variable_or_write_node
                    local_variable_and_write_node local_variable_target_node),
       do: MapSet.put(assigned_children(node), n)

  defp assigned(%{"type" => t} = node)
       when t in ~w(instance_variable_write_node instance_variable_operator_write_node instance_variable_or_write_node
                    instance_variable_and_write_node instance_variable_target_node super_node forwarding_super_node),
       do: MapSet.put(assigned_children(node), "__self__")

  # calls of mutating methods rebind their receiver and inout argument variables
  defp assigned(%{"type" => "call_node", "name" => name} = node) do
    case Process.get(:rubeam_mut, %{}) do
      %{^name => m} -> assigned_mut(node, m)
      _ -> send_args_assigned(node, assigned_call(node))
    end
  end

  # `x[i] += 1`, `@x[i][j] |= y`, `@x.n += 1`, `self.n ||= 1`
  defp assigned(%{"type" => t, "receiver" => r} = node)
       when t in ~w(index_operator_write_node index_or_write_node index_and_write_node call_operator_write_node call_or_write_node call_and_write_node),
       do: receiver_assigned(r, assigned_children(node))

  defp assigned(%{"type" => _} = node), do: assigned_children(node)
  defp assigned(list) when is_list(list), do: Enum.reduce(list, MapSet.new(), &MapSet.union(assigned(&1), &2))
  defp assigned(_), do: MapSet.new()

  # (an object whose own `each` changes it: see held_receiver)
  defp loop_receiver(s, %{"name" => name, "receiver" => r}) do
    case Process.get(:rubeam_mut, %{}) do
      %{^name => %{self: true}} -> receiver_assigned(r, s)
      _ -> s
    end
  end

  defp assigned_mut(node, m) do
    s = assigned_children(node)

    s = if m.self, do: receiver_assigned(node["receiver"], s), else: s
    s = send_args_assigned(node, s)

    Enum.reduce(m.inout, s, fn i, s ->
      case RuBEAM.Mutation.arg_at(node, i) do
        %{"type" => "local_variable_read_node", "name" => l} -> MapSet.put(s, l)
        %{"type" => t} when t in ["instance_variable_read_node", "self_node"] -> MapSet.put(s, "__self__")
        _ -> s
      end
    end)
  end

  # the variable a change of this receiver goes back into
  defp receiver_assigned(receiver, s) do
    case receiver do
      nil -> MapSet.put(s, "__self__")
      %{"type" => "self_node"} -> MapSet.put(s, "__self__")
      %{"type" => "instance_variable_read_node"} -> MapSet.put(s, "__self__")
      %{"type" => "local_variable_read_node", "name" => l} -> MapSet.put(s, l)
      %{"type" => "call_node", "name" => "[]"} = r ->
        case RuBEAM.Mutation.root(r) do
          %{"type" => "local_variable_read_node", "name" => l} -> MapSet.put(s, l)
          %{"type" => "instance_variable_read_node"} -> MapSet.put(s, "__self__")
          # `cfg.lists[:k] << x`
          nil -> r |> indexed() |> indexed_root_var(s)
        end
      %{"type" => "call_node"} = r -> reader_root_var(r, s)
      _ -> s
    end
  end

  defp indexed(%{"type" => "call_node", "name" => "[]", "receiver" => %{} = r}), do: indexed(r)
  defp indexed(r), do: r

  defp indexed_root_var(%{"type" => "call_node", "name" => name, "arguments" => nil, "block" => nil} = r, s) when name != "[]", do: reader_root_var(r, s)
  defp indexed_root_var(_, s), do: s

  # `v.public_send(m, self, x)` rebinds self and x (see c_mutating_cow)
  defp send_args_assigned(%{"name" => s, "arguments" => %{"arguments" => [_ | args]}}, set) when s in ["send", "public_send", "__send__"] do
    Enum.reduce(args, set, fn
      %{"type" => "local_variable_read_node", "name" => l}, set -> MapSet.put(set, l)
      %{"type" => "self_node"}, set -> MapSet.put(set, "__self__")
      _, set -> set
    end)
  end

  defp send_args_assigned(_, set), do: set

  # `record.errors.add(x)`: the change goes back into the chain's root variable
  defp reader_root_var(r, s) do
    if RuBEAM.Mutation.fresh_value?(r) do
      s
    else
      case RuBEAM.Mutation.reader_root(r) do
        {:local, l} -> MapSet.put(s, l)
        x when x in [:self, :ivar] -> MapSet.put(s, "__self__")
        _ -> s
      end
    end
  end

  defp hoist_args?(n, args) do
    before_last = args |> Enum.flat_map(&arg_values/1) |> Enum.drop(-1)

    Enum.any?(before_last, &(MapSet.size(assigned(&1)) > 0)) or
      (on_self?(n["receiver"]) and Enum.any?(args, &MapSet.member?(assigned(&1), "__self__"))) or
      changes_receiver?(n, args) or changes_earlier?(args)
  end

  # `seq(io, io.int)`: the first argument is the object the second one changes,
  # so it's read once they have all run (see hoist_args). Read before, the method
  # would get the old one, and what it made of that would replace the change.
  # (Assigned anew instead, `f(x, x = 1)`, it's the old one.)
  defp changes_earlier?([a | rest]), do: changed_by?(a, rest) or changes_earlier?(rest)
  defp changes_earlier?([]), do: false

  defp changed_by?(%{"type" => "local_variable_read_node", "name" => l}, later), do: changes_local?(l, later)
  defp changed_by?(%{"type" => "self_node"}, later), do: MapSet.member?(assigned(later), "__self__")
  # (only a change made to it right there: a method of self's may assign @x anew)
  defp changed_by?(%{"type" => "instance_variable_read_node", "name" => i}, later), do: changes_ivar?(later, i)
  defp changed_by?(%{"type" => "keyword_hash_node", "elements" => es}, later) do
    vs = Enum.flat_map(es, &List.wrap(&1["value"]))
    vs |> with_later() |> Enum.any?(fn {v, more} -> changed_by?(v, more ++ later) end)
  end
  defp changed_by?(_, _), do: false

  @doc "for the interpreter, which sees that a variable differs: whether `later` changed its object, or assigned it anew"
  def changed_not_assigned?(%{"type" => "local_variable_read_node", "name" => l}, later), do: not writes_local?(later, l)
  def changed_not_assigned?(%{"type" => "self_node"}, _), do: true
  def changed_not_assigned?(%{"type" => "instance_variable_read_node", "name" => i}, later), do: calls_ivar?(later, i)

  defp calls_ivar?(%{"type" => "call_node", "receiver" => %{"type" => "instance_variable_read_node", "name" => i}}, i), do: true
  defp calls_ivar?(%{"type" => _} = n, i), do: n |> Types.children() |> calls_ivar?(i)
  defp calls_ivar?(ns, i) when is_list(ns), do: Enum.any?(ns, &calls_ivar?(&1, i))
  defp calls_ivar?(_, _), do: false

  defp changes_ivar?(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "instance_variable_read_node", "name" => i}} = n, i),
    do: mutator?(m) or match?(%{^m => %{self: true}}, Process.get(:rubeam_mut, %{})) or n |> Types.children() |> changes_ivar?(i)
  defp changes_ivar?(%{"type" => t}, _) when t in ~w(def_node class_node module_node lambda_node), do: false
  defp changes_ivar?(%{"type" => _} = n, i), do: n |> Types.children() |> changes_ivar?(i)
  defp changes_ivar?(ns, i) when is_list(ns), do: Enum.any?(ns, &changes_ivar?(&1, i))
  defp changes_ivar?(_, _), do: false

  # `s + s.slice!(0)`, `r.items.push(r.items.pop)`: the receiver is the object the
  # argument changes. (Assigned anew instead, `x + (x = 1)`, it's the old one; and
  # `x.size + x.pop` reads the size first.)
  defp changes_receiver?(%{"receiver" => %{"type" => "local_variable_read_node", "name" => l}}, args), do: changes_local?(l, args)

  defp changes_receiver?(%{"receiver" => %{"type" => "call_node", "arguments" => nil} = r, "name" => name}, args) do
    changes? = mutator?(name) or match?(%{^name => %{self: true}}, Process.get(:rubeam_mut, %{}))

    case changes? && RuBEAM.Mutation.reader_root(r) do
      {:local, l} -> changes_local?(l, args)
      _ -> false
    end
  end

  # (`@l << take`, where `take` pops from @l: what a method of self's changed)
  defp changes_receiver?(%{"receiver" => %{"type" => "instance_variable_read_node", "name" => i}, "name" => name}, args),
    do: changes_ivar?(args, i) or (mutator?(name) and MapSet.member?(assigned(args), "__self__"))

  # `@h[:k] << @h[:k].pop`: only a change made through the same path is one to the
  # receiver (`h[:k] << h.delete(:k)` has the list that was there)
  defp changes_receiver?(%{"receiver" => %{"type" => "call_node", "name" => "[]"} = r}, args),
    do: steady_path?(r) and changes_path?(args, unplaced(r))

  defp changes_receiver?(_, _), do: false

  # indexes and readers from a variable: what can be read again after the arguments
  defp steady_path?(%{"type" => t}) when t in ["local_variable_read_node", "instance_variable_read_node", "self_node"], do: true
  defp steady_path?(%{"type" => "call_node", "name" => "[]", "block" => nil, "receiver" => %{} = r, "arguments" => %{"arguments" => ks}}),
    do: Enum.all?(ks, &steady_key?/1) and steady_path?(r)
  defp steady_path?(%{"type" => "call_node", "arguments" => nil, "block" => nil, "receiver" => %{} = r}), do: steady_path?(r)
  defp steady_path?(_), do: false

  defp steady_key?(%{"type" => t}), do: t in ~w(symbol_node string_node integer_node local_variable_read_node instance_variable_read_node)

  defp changes_path?(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "call_node", "name" => "[]"} = r} = n, path),
    do: (mutator?(m) and unplaced(r) == path) or n |> Types.children() |> changes_path?(path)
  defp changes_path?(%{"type" => t}, _) when t in ~w(def_node class_node module_node lambda_node), do: false
  defp changes_path?(%{"type" => _} = n, path), do: n |> Types.children() |> changes_path?(path)
  defp changes_path?(ns, path) when is_list(ns), do: Enum.any?(ns, &changes_path?(&1, path))
  defp changes_path?(_, _), do: false

  # a steady path without its lines and the compiler's marks
  defp unplaced(%{"type" => "call_node"} = n),
    do: {n["name"], unplaced(n["receiver"]), Enum.map((n["arguments"] && n["arguments"]["arguments"]) || [], &unplaced/1)}
  defp unplaced(%{"type" => t} = n), do: {t, n["name"] || n["unescaped"] || n["value"]}
  defp unplaced(other), do: other

  defp changes_local?(l, args), do: MapSet.member?(assigned(args), l) and not writes_local?(args, l)

  defp writes_local?(%{"type" => t, "name" => l}, l)
       when t in ~w(local_variable_write_node local_variable_operator_write_node local_variable_or_write_node
                    local_variable_and_write_node local_variable_target_node), do: true

  defp writes_local?(%{"type" => _} = n, l), do: n |> Types.children() |> writes_local?(l)
  defp writes_local?(ns, l) when is_list(ns), do: Enum.any?(ns, &writes_local?(&1, l))
  defp writes_local?(_, _), do: false

  defp on_self?(nil), do: true
  defp on_self?(%{"type" => "self_node"}), do: true
  defp on_self?(_), do: false

  # the expressions of an argument, in the order they run (`**h` and `n: v`
  # are one node; `&b` runs after them all)
  defp arg_values(%{"type" => "keyword_hash_node", "elements" => es}), do: Enum.flat_map(es, &arg_values/1)
  defp arg_values(%{"type" => "assoc_node", "key" => k, "value" => v}), do: [k, v]
  defp arg_values(%{"type" => "assoc_splat_node", "value" => v}), do: List.wrap(v)
  defp arg_values(%{"type" => t}) when t in ["block_argument_node", "forwarding_arguments_node"], do: []
  defp arg_values(%{"type" => "splat_node", "expression" => e}), do: List.wrap(e)
  defp arg_values(a), do: [a]

  # {writes to temporaries, the arguments reading them}
  defp hoist_args(args) do
    {reads, writes} =
      Enum.map_reduce(with_later(args), [], fn {a, later}, writes ->
        case a do
          %{"type" => "keyword_hash_node", "elements" => es} ->
            {es, writes} =
              Enum.map_reduce(with_later(es), writes, fn
                {%{"type" => t, "value" => %{} = v} = e, more}, writes when t in ["assoc_node", "assoc_splat_node"] ->
                  # (`**h` copies: what a later argument takes out of h is in it)
                  {r, w} = if t == "assoc_node" and changed_by?(v, more ++ later), do: {v, []}, else: hoist_arg(v)
                  {%{e | "value" => r}, w ++ writes}

                {e, _}, writes ->
                  {e, writes}
              end)

            {%{a | "elements" => es}, writes}

          %{"type" => "splat_node", "expression" => %{} = e} ->
            {r, w} = hoist_arg(e)
            {%{a | "expression" => r}, w ++ writes}

          %{"type" => t} when t in ["block_argument_node", "splat_node", "forwarding_arguments_node"] ->
            {a, writes}

          _ ->
            {r, w} = if changed_by?(a, later), do: {a, []}, else: hoist_arg(a)
            {r, w ++ writes}
        end
      end)

    {Enum.reverse(writes), reads}
  end

  # [{a, [b, c]}, {b, [c]}, {c, []}]
  defp with_later([a | rest]), do: [{a, rest} | with_later(rest)]
  defp with_later([]), do: []

  # (the read keeps the argument it stands for: a changed argument goes back to
  # it too, `build_joins(arel.join_sources, aliases)`)
  defp hoist_arg(%{"type" => t} = a) when t in ["symbol_node", "string_node", "integer_node", "nil_node", "true_node", "false_node"], do: {a, []}

  defp hoist_arg(a) do
    t = "__arg#{RuBEAM.Fresh.id()}"

    {%{"type" => "local_variable_read_node", "name" => t, "line" => a["line"], "__orig" => a},
     [%{"type" => "local_variable_write_node", "name" => t, "value" => a, "line" => a["line"]}]}
  end

  # `x << 1`, `h[k] = v`, `o.a = 1` rebind their receiver variable
  defp assigned_call(%{"receiver" => %{"type" => rt} = r, "name" => name} = node)
       when rt in ["local_variable_read_node", "instance_variable_read_node"] do
    s = assigned_children(node)
    if mutator?(name), do: MapSet.put(s, if(rt == "local_variable_read_node", do: r["name"], else: "__self__")), else: s
  end

  defp assigned_call(%{"receiver" => nil, "name" => name} = node) when name in ["instance_eval", "instance_exec", "instance_variable_set", "remove_instance_variable"],
    do: MapSet.put(assigned_children(node), "__self__")

  defp assigned_call(%{"receiver" => %{"type" => "self_node"}, "name" => name} = node) do
    s = assigned_children(node)
    if mutator?(name), do: MapSet.put(s, "__self__"), else: s
  end

  defp assigned_call(%{"receiver" => %{"type" => "call_node", "name" => "[]"} = r, "name" => name} = node) do
    s = assigned_children(node)
    if mutator?(name), do: receiver_assigned(r, s), else: s
  end

  defp assigned_call(%{"receiver" => %{"type" => "call_node", "arguments" => nil} = r, "name" => name} = node) do
    s = assigned_children(node)
    if mutator?(name), do: reader_root_var(r, s), else: s
  end

  defp assigned_call(node), do: assigned_children(node)

  defp assigned_children(node), do: node |> Types.children() |> assigned()

  defp threadable(names, ctx) do
    names
    |> MapSet.difference(ctx.captured)
    |> then(fn s -> if ctx.init? or ctx.mut?, do: s, else: MapSet.delete(s, "__self__") end)
    |> Enum.sort()
  end

  defp prebind(names, ctx) do
    pre = for n <- names, not MapSet.member?(ctx.vars, n), n != "__self__", do: quote(do: unquote(v(n)) = nil)
    {pre, %{ctx | vars: MapSet.union(ctx.vars, MapSet.new(names))}}
  end

  # Run `build.(wrap)` where `wrap.(branch)` makes each branch return {value, vars...}.
  defp thread(pre, names, build) do
    if names == [] do
      block(pre ++ [build.(& &1)])
    else
      t = tmp()
      vars = Enum.map(names, &v/1)
      wrap = fn b -> block([{:=, [], [t, b]}, tup([t | vars])]) end
      block(pre ++ [{:=, [], [tup([t | vars]), build.(wrap)]}, t])
    end
  end

  # ===================================================================
  # Statement sequences (tail = false | :method | :mut | :block). :mut is :method
  # for mutating methods: every value leaving the method is {value, self, outs}.
  # ===================================================================

  defp c_seq(nil, ctx, :mut), do: {quote(do: {nil, rb_self, unquote(ctx.mconv)}), ctx}
  defp c_seq(nil, ctx, _tail), do: {nil, ctx}
  defp c_seq(%{"type" => "statements_node", "body" => body}, ctx, tail), do: c_list(body, ctx, tail)
  defp c_seq(%{"type" => "else_node", "statements" => s}, ctx, tail), do: c_seq(s, ctx, tail)
  defp c_seq(node, ctx, :discard), do: c_stmt(node, ctx)
  defp c_seq(node, ctx, tail), do: if(tail, do: c_tail(node, ctx, tail), else: c(node, ctx))

  defp c_list([], ctx, :mut), do: c_seq(nil, ctx, :mut)
  defp c_list([], ctx, _), do: {nil, ctx}

  # Value unused (loop bodies): every statement is compiled as a statement.
  defp c_list(stmts, ctx, :discard) do
    {qs, ctx} =
      Enum.map_reduce(stmts, ctx, fn s, ctx ->
        {q, ctx} = c_stmt(s, ctx)
        {block([q | call_stores(s, ctx)]), ctx}
      end)

    {block(qs ++ [nil]), ctx}
  end

  defp c_list([s], ctx, false) do
    {q, ctx} = c(s, ctx)

    case call_stores(s, ctx) do
      [] -> {q, ctx}
      stores -> (t = tmp(); {block([quote(do: unquote(t) = unquote(q)) | stores] ++ [t]), ctx})
    end
  end

  defp c_list([s], ctx, mode) when mode in [:method, :mut] and not ctx.in_block do
    if early_loop?(s), do: c_while(s, ctx, s["type"] == "until_node", {mode, []}), else: c_tail(s, ctx, mode)
  end

  defp c_list([s], ctx, tail), do: c_tail(s, ctx, tail)

  defp c_list([s | rest], ctx, mode) when mode in [:method, :mut] and not ctx.in_block do
    cond do
      early_loop?(s) -> c_while(s, ctx, s["type"] == "until_node", {mode, rest})
      true -> c_list_guard([s | rest], ctx, mode)
    end
  end

  defp c_list([s | rest], ctx, tail), do: seq(s, rest, ctx, tail)

  defp c_list_guard([s | rest], ctx, mode) do
    if guard_return?(s) do
      {pq, ctx} = c(s["predicate"], ctx)
      {b1, _} = c_list(body_list(s["statements"]), ctx, mode)
      {b2, _} = c_list(rest, ctx, mode)

      q =
        if s["type"] == "if_node",
          do: quote(do: if(unquote(pq), do: unquote(b1), else: unquote(b2))),
          else: quote(do: if(unquote(pq), do: unquote(b2), else: unquote(b1)))

      {q, ctx}
    else
      seq(s, rest, ctx, mode)
    end
  end

  defp seq(s, rest, ctx, tail) do
    {q, ctx} = c_stmt(s, ctx)
    q = block([q | call_stores(s, ctx)])
    {rq, ctx} = c_list(rest, ctx, tail)

    rest_list =
      case rq do
        {:__block__, [], l} -> l
        x -> [x]
      end

    {block([q | rest_list]), ctx}
  end

  defp guard_return?(%{"type" => t, "statements" => %{"body" => body}} = s) when t in ["if_node", "unless_node"] do
    other = if t == "if_node", do: s["subsequent"], else: s["else_clause"]
    other == nil and body != [] and List.last(body)["type"] == "return_node"
  end

  defp guard_return?(_), do: false

  # A statement whose value is unused. Lets vec-mode mutations skip the
  # vec -> list conversion their value would otherwise need.
  defp c_stmt(%{"type" => "call_node"} = n, ctx) do
    if vec_mut?(n, ctx), do: c_vec_mut(n, ctx, :discard), else: c(n, ctx)
  end

  defp c_stmt(%{"type" => "if_node"} = n, ctx), do: c_if(n["predicate"], n["statements"], n["subsequent"], ctx, :discard)
  defp c_stmt(%{"type" => "unless_node"} = n, ctx), do: c_if(n["predicate"], n["else_clause"], n["statements"], ctx, :discard)
  defp c_stmt(%{"type" => "case_node"} = n, ctx), do: if(n2 = case_as_if(n), do: c_stmt(n2, ctx), else: c_case(n, ctx, :discard))
  defp c_stmt(n, ctx), do: c(n, ctx)

  # --- vec-mode locals (spike) ---------------------------------------------
  # A local indexed inside a loop (`a[i]`, `a[i] = v`, `a[i] += 1`, `a.pop`) is
  # kept as a vec (tuple / persistent vector) within its scope. Assignments convert to a vec, every
  # other read converts back (RT.unvec), so vecs never escape the variable.
  defp vec_candidates(stmts) do
    stmts |> Enum.flat_map(&loops_in/1) |> Enum.flat_map(&indexed_names/1) |> MapSet.new()
  end

  @no_descend ~w(def_node class_node module_node block_node lambda_node)
  defp loops_in(%{"type" => "call_node", "name" => n, "block" => %{"type" => "block_node", "body" => b}} = node)
       when n in ["times", "upto", "downto", "each", "each_with_index", "each_char", "each_index", "reverse_each", "each_key", "each_value", "each_pair"] do
    rest = node |> Map.delete("block") |> Types.children() |> Enum.flat_map(&loops_in/1)
    if b, do: [b | loops_in(b)] ++ rest, else: rest
  end

  defp loops_in(%{"type" => t}) when t in @no_descend, do: []

  defp loops_in(%{"type" => t} = n) when t in ["while_node", "until_node"],
    do: [n | Enum.flat_map(Types.children(n), &loops_in/1)]

  defp loops_in(%{} = n), do: Enum.flat_map(Types.children(n), &loops_in/1)
  defp loops_in(_), do: []

  defp indexed_names(%{"type" => t}) when t in @no_descend, do: []

  defp indexed_names(%{"type" => t, "receiver" => %{"type" => "local_variable_read_node", "name" => r}} = n)
       when t in ["index_operator_write_node", "index_or_write_node"],
       do: [r | Enum.flat_map(Types.children(n), &indexed_names/1)]

  defp indexed_names(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "local_variable_read_node", "name" => r}} = n)
       when m in ["[]", "[]=", "pop"],
       do: [r | Enum.flat_map(Types.children(n), &indexed_names/1)]

  defp indexed_names(%{} = n), do: Enum.flat_map(Types.children(n), &indexed_names/1)
  defp indexed_names(_), do: []

  # Whole-program: a local is also vec-mode if a loop passes it to a parameter
  # that is vec-mode in every method the (implicit-self) call can reach. Iterate
  # to a fixpoint so arrays forwarded through helper chains stay vecs.
  # Returns %{scope_key => MapSet(local names)}; keys are {class | :top, method} and :main.
  defp vec_analysis(ctx, main_stmts) do
    params = fn d -> d["parameters"] |> RuBEAM.Interpreter.params() |> then(&MapSet.new(positional(&1))) end

    scopes =
      [{:main, :top, main_stmts, MapSet.new()}] ++
        for({m, d} <- ctx.top, do: {{:top, m}, :top, body_list(d["body"]), params.(d)}) ++
        for({c, info} <- ctx.classes, {m, d} <- info.methods, do: {{c, m}, c, body_list(d["body"]), params.(d)}) ++
        for {c, info} <- ctx.classes, {m, d} <- info.smethods, do: {{c, "self." <> m}, {:s, c}, body_list(d["body"]), params.(d)}

    init = Map.new(scopes, fn {k, _, _, _} -> {k, {MapSet.new(), MapSet.new()}} end)
    sets = scopes |> Enum.map(&vec_facts(&1, ctx)) |> vec_fix(init, 0)
    for {{:rubeam_vec_targets, _, _, _} = k, _} <- Process.get(), do: Process.delete(k)
    sets
  end

  # Per scope: {all vec-mode names, params to convert on entry}.
  #   * loop-based: indexed in a loop, or passed in a loop to an accepting param
  #     -> vec-mode; params among them are converted on entry
  #   * tolerant params: indexed or forwarded anywhere else -> vec-mode codegen
  #     (accept a vec as-is, still work on lists) but no entry conversion
  #
  # What a body says doesn't change from one round to the next, so it's read
  # once (vec_facts); a round only asks again which parameters accept a vec.
  defp vec_fix(facts, sets, n) do
    full = Map.new(sets, fn {k, {all, _}} -> {k, all} end)
    names = fn {indexed, passed} -> for({params, x} <- passed, Enum.all?(params, fn {key, p} -> MapSet.member?(full[key] || MapSet.new(), p) end), into: indexed, do: x) end

    new =
      Map.new(facts, fn {k, in_loops, anywhere, params} ->
        in_loops = names.(in_loops)
        tolerant = MapSet.intersection(names.(anywhere), params)
        {k, {MapSet.union(in_loops, tolerant), MapSet.intersection(in_loops, params)}}
      end)

    if new == sets or n > 20, do: new, else: vec_fix(facts, new, n + 1)
  end

  # {scope key, what its loops index and pass on, what the whole body does, params}
  defp vec_facts({k, scope, body, params}, ctx) do
    facts = fn nodes -> {MapSet.new(Enum.flat_map(nodes, &indexed_names/1)), Enum.uniq(Enum.flat_map(nodes, &passed_names(&1, scope, ctx)))} end
    {k, facts.(Enum.flat_map(body, &loops_in/1)), facts.(body), params}
  end

  # Locals passed (inside this loop) to a method's parameter, which may accept a
  # vec: [{that parameter in each method the call can reach, name}]
  defp passed_names(%{"type" => t}, _, _) when t in @no_descend, do: []

  defp passed_names(%{"type" => "call_node", "receiver" => nil, "block" => nil, "arguments" => %{"arguments" => args}} = n, scope, ctx) do
    locals = for {%{"type" => "local_variable_read_node", "name" => x}, k} <- Enum.with_index(args), do: {x, k}
    targets = if locals != [], do: positional_targets(n["name"], scope, ctx), else: []

    own =
      for {x, k} <- locals, targets != [], ps = Enum.map(targets, fn {key, ps} -> {key, Enum.at(ps, k)} end),
          Enum.all?(ps, &elem(&1, 1)), do: {ps, x}

    own ++ Enum.flat_map(Types.children(n), &passed_names(&1, scope, ctx))
  end

  defp passed_names(%{} = n, scope, ctx), do: Enum.flat_map(Types.children(n), &passed_names(&1, scope, ctx))
  defp passed_names(_, _, _), do: []

  # call_targets, as [{scope key, its positional parameters}] ([] where it has
  # others too), remembered: finding them looks at every class
  defp positional_targets(name, scope, ctx) do
    key = {:rubeam_vec_targets, ctx.main, scope, name}

    Process.get(key) ||
      tap(
        Enum.map(call_targets(name, scope, ctx), fn {k, d} ->
          ps = RuBEAM.Interpreter.params(d["parameters"])
          {k, if(ps.rest == nil and ps.kw == [] and ps.kwrest == nil, do: positional(ps), else: [])}
        end),
        &Process.put(key, &1)
      )
  end

  # Every method an implicit-self call `name(...)` from `scope` can reach, as
  # [{scope_key, def}], or [] when it can't be resolved statically.
  # class methods / module functions: implicit self is the class
  defp call_targets(name, {:s, class}, ctx) do
    case find_method(ctx, class, name, :smethods) do
      {_, owner} -> [{{owner.name, "self." <> name}, owner.smethods[name]}]
      nil -> call_targets(name, :top, ctx)
    end
  end

  defp call_targets(name, :top, ctx) do
    case ctx.top[name] do
      nil -> []
      d -> [{{:top, name}, d}]
    end
  end

  defp call_targets(name, class, ctx) do
    found = for c <- subclasses(ctx, class), do: find_method(ctx, c, name)

    cond do
      Enum.all?(found, &match?({:method, _}, &1)) and found != [] ->
        Enum.map(found, fn {:method, o} -> {{o.name, name}, o.methods[name]} end) |> Enum.uniq_by(&elem(&1, 0))

      Enum.all?(found, &is_nil/1) ->
        call_targets(name, :top, ctx)

      true ->
        []
    end
  end

  defp accepts?([], _, _), do: false

  defp accepts?(targets, k, sets) do
    Enum.all?(targets, fn {key, d} ->
      ps = RuBEAM.Interpreter.params(d["parameters"])

      ps.rest == nil and (ps.kw == [] and ps.kwrest == nil) and
        case Enum.at(positional(ps), k) do
          nil -> false
          p -> MapSet.member?(Map.get(sets, key, MapSet.new()), p)
        end
    end)
  end

  # At a call site: hand vec locals to vec-accepting params as-is (no unvec).
  defp pass_vecs(%{"arguments" => %{"arguments" => args} = a} = n, ctx) when ctx.vecs != %MapSet{} do
    scope =
      case ctx.kind do
        :instance -> ctx.class
        :class -> {:s, ctx.class}
        _ -> :top
      end

    targets = call_targets(n["name"], scope, ctx)

    args =
      args
      |> Enum.with_index()
      |> Enum.map(fn
        {%{"type" => "local_variable_read_node", "name" => x} = arg, k} ->
          if vec_local?(arg, ctx) and accepts?(targets, k, ctx.vec_sets),
            do: %{"type" => "__q__", "q" => v(x)},
            else: arg

        {arg, _} ->
          arg
      end)

    %{a | "arguments" => args}
  end

  defp pass_vecs(n, _ctx), do: n["arguments"]

  # Inline fast paths for small vecs ({:vt, tuple}, in-range index); everything
  # else (negative index, out of range, non-vec value) goes through the runtime.
  defp vget_q(var, iq) do
    i = tmp()
    t = tmp()

    quote do
      unquote(i) = unquote(iq)

      case unquote(var) do
        {:vt, unquote(t)} when is_integer(unquote(i)) and unquote(i) >= 0 and unquote(i) < tuple_size(unquote(t)) ->
          elem(unquote(t), unquote(i))

        {:pv, n, _, _} = unquote(t) when is_integer(unquote(i)) and unquote(i) >= 0 and unquote(i) < n ->
          RuBEAM.PVec.get(unquote(t), unquote(i))

        _ ->
          RT.vget(env(), unquote(var), unquote(i))
      end
    end
  end

  # -> quoted {value, new_var}
  defp vset_q(var, iq, xq) do
    {i, x, t} = {tmp(), tmp(), tmp()}

    quote do
      unquote(i) = unquote(iq)
      unquote(x) = unquote(xq)

      case unquote(var) do
        {:vt, unquote(t)} when is_integer(unquote(i)) and unquote(i) >= 0 and unquote(i) < tuple_size(unquote(t)) ->
          {unquote(x), {:vt, put_elem(unquote(t), unquote(i), unquote(x))}}

        {:pv, n, _, _} = unquote(t) when is_integer(unquote(i)) and unquote(i) >= 0 and unquote(i) < n ->
          {unquote(x), RuBEAM.PVec.set(unquote(t), unquote(i), unquote(x))}

        _ ->
          RT.vset(env(), unquote(var), unquote(i), unquote(x))
      end
    end
  end

  defp vec_local?(%{"type" => "local_variable_read_node", "name" => r}, ctx),
    do: MapSet.member?(ctx.vecs, r) and MapSet.member?(ctx.vars, r)

  defp vec_local?(_, _), do: false

  defp plain_args(n, k) do
    case n["arguments"] do
      nil -> k == 0
      %{"arguments" => as} -> length(as) == k and Enum.all?(as, &(&1["type"] not in ["splat_node", "keyword_hash_node", "block_argument_node"]))
    end
  end

  defp vec_mut?(%{"type" => "call_node", "name" => m, "block" => nil, "receiver" => r} = n, ctx) do
    vec_local?(r, ctx) and not MapSet.member?(ctx.captured, r["name"]) and
      ((m in ["<<", "push"] and plain_args(n, 1)) or (m == "[]=" and plain_args(n, 2)) or (m == "pop" and plain_args(n, 0)))
  end

  defp vec_mut?(_, _), do: false

  defp c_vec_mut(n, ctx, mode) do
    var = v(n["receiver"]["name"])
    {aq, _, ctx} = c_args(n["arguments"], ctx)
    t = tmp()

    q =
      case {n["name"], aq} do
        {m, [x]} when m in ["<<", "push"] ->
          set = quote(do: unquote(var) = RT.vpush(env(), unquote(var), unquote(x)))
          if mode == :discard, do: block([set, nil]), else: block([set, quote(do: RT.unvec(unquote(var)))])

        {"[]=", [i, x]} ->
          block([quote(do: {unquote(t), unquote(var)} = unquote(vset_q(var, i, x))), t])

        {"pop", []} ->
          block([quote(do: {unquote(t), unquote(var)} = RT.vpop(env(), unquote(var))), t])
      end

    {q, ctx}
  end

  # Tail position: no var threading needed; return/next become plain values.
  defp c_tail(%{"type" => "return_node", "arguments" => a}, %{ret_init: true} = ctx, :method) when not ctx.in_block do
    {q, ctx} = c_args_value(a, ctx)
    {quote(do: (_ = unquote(q); rb_self)), ctx}
  end

  defp c_tail(%{"type" => "return_node", "arguments" => a}, ctx, :method) when not ctx.in_block and ctx.mconv == nil,
    do: c_args_value(a, ctx)
  defp c_tail(%{"type" => "return_node", "arguments" => a}, ctx, :mut) when not ctx.in_block do
    {q, ctx} = c_args_value(a, ctx)
    # bound first: the value may itself rebind rb_self (`return bump`)
    {quote(do: (rb_ret_v = unquote(q); {rb_ret_v, rb_self, unquote(ctx.mconv)})), ctx}
  end

  defp c_tail(%{"type" => "next_node", "arguments" => a}, ctx, :block), do: c_args_value(a, ctx)

  defp c_tail(%{"type" => "if_node"} = n, ctx, tail) do
    {pq, ctx} = c_pred(n["predicate"], ctx)
    {b1, _} = c_seq(n["statements"], ctx, tail)
    {b2, _} = c_seq(n["subsequent"], ctx, tail)
    {annotate(quote(do: if(unquote(pq), do: unquote(b1), else: unquote(b2))), n["line"]), ctx}
  end

  defp c_tail(%{"type" => "unless_node"} = n, ctx, tail) do
    {pq, ctx} = c_pred(n["predicate"], ctx)
    {b1, _} = c_seq(n["statements"], ctx, tail)
    {b2, _} = c_seq(n["else_clause"], ctx, tail)
    {quote(do: if(unquote(pq), do: unquote(b2), else: unquote(b1))), ctx}
  end

  defp c_tail(%{"type" => "case_node"} = n, ctx, tail), do: if(n2 = case_as_if(n), do: c_tail(n2, ctx, tail), else: c_case(n, ctx, tail))

  defp c_tail(n, ctx, :mut) do
    # bindings made by the value (e.g. a mutating call on self) flow into the tuple
    {q, ctx} = c(n, ctx)
    r = tmp()
    {block([quote(do: unquote(r) = unquote(q)), quote(do: {unquote(r), rb_self, unquote(ctx.mconv)})]), ctx}
  end

  defp c_tail(n, ctx, _), do: c(n, ctx)

  defp c_args_value(nil, ctx), do: {nil, ctx}

  defp c_args_value(%{"arguments" => [a]}, ctx), do: c(a, ctx)

  defp c_args_value(args, ctx) do
    {aq, kw, ctx} = c_args(args, ctx)
    {if(kw, do: quote(do: unquote(aq) ++ [unquote(pairs_hash(kw))]), else: aq), ctx}
  end

  # ===================================================================
  # Expressions
  # ===================================================================

  defp c(nil, ctx), do: {nil, ctx}
  # evaluated already (see hold_receiver)
  defp c(%{"__held" => t}, ctx), do: {t, ctx}

  # (a yield passing variables is wrapped further in, see __yb_yield)
  defp c(%{"__sync" => %{} = sync} = n, ctx)
       when not (:erlang.map_get("type", n) == "yield_node" and is_map(:erlang.map_get("arguments", n)) and not is_map_key(n, "__yb")) do
    {q, ctx} = c(Map.delete(n, "__sync"), ctx)
    {synced(q, sync, ctx), ctx}
  end


  # `[c.update(5), c.n]`, `f(x += 1, x)`, `"#{q.shift} #{q.size}"`: operands run in
  # order. Elixir binds the elements of a list side by side, so when one
  # changes a variable that a later one uses, they're evaluated one by one first
  defp c(%{"type" => t} = n, ctx)
       when t in ["array_node", "hash_node", "interpolated_string_node", "interpolated_symbol_node", "call_node", "super_node", "yield_node"] and
              not is_map_key(n, "__ordered") do
    # (`x << a << b`: each add on its own, when it comes to that)
    chain? = not is_map_key(n, "__plain_chain") and RuBEAM.Mutation.adds?(n)
    n = if chain?, do: n, else: Map.put(n, "__ordered", true)

    case if(chain?, do: :chain, else: ordered(n)) do
      :chain -> node(t, n, ctx)
      nil -> c(n, ctx)
      {sets, n2} -> c(%{"type" => "parentheses_node", "line" => n["line"], "body" => %{"type" => "statements_node", "line" => n["line"], "body" => sets ++ [n2]}}, ctx)
    end
  end

  defp c(%{"type" => t, "line" => line} = n, ctx) do
    {q, ctx} = if collect?(), do: node_or_report(t, n, ctx), else: node(t, n, ctx)
    {annotate(q, line), ctx}
  end

  defp c(%{"type" => t} = n, ctx), do: node(t, n, ctx)

  @inert ~w(integer_node float_node string_node symbol_node true_node false_node nil_node self_node constant_read_node
            constant_path_node local_variable_read_node instance_variable_read_node lambda_node regular_expression_node block_argument_node)

  defp ordered(n) do
    ops = operands(n)

    if match?([_, _ | _], ops) and Enum.any?(ops, fn {_, o} -> o["type"] not in @inert end) do
      ws = Enum.map(ops, fn {_, o} -> if o["type"] in @inert, do: MapSet.new(), else: assigned(o) end)

      # the last operand that changes what one after it uses
      last =
        ws
        |> Enum.with_index()
        |> Enum.filter(fn {w, i} ->
          MapSet.size(w) > 0 and
            Enum.any?(Enum.drop(Enum.zip(ops, ws), i + 1), fn {{_, o}, w2} -> not MapSet.disjoint?(w, w2) or uses_any?(o, w) end)
        end)
        |> List.last()

      if last, do: order(n, ops, ws, elem(last, 1))
    end
  end

  defp order(n, ops, ws, last) do
    l = n["line"]

    ops
    |> Enum.take(last + 1)
    |> Enum.with_index()
    |> Enum.reduce({[], n}, fn {{path, o}, i}, {sets, n} ->
      later = ws |> Enum.slice((i + 1)..last//1) |> Enum.reduce(MapSet.new(), &MapSet.union/2)

      # (a variable nobody changes meanwhile stays itself: the method called may
      # update it)
      if o["type"] in @inert and not uses_any?(o, later) do
        {sets, n}
      else
        t = "__op#{RuBEAM.Fresh.id()}"
        {sets ++ [%{"type" => "local_variable_write_node", "name" => t, "value" => o, "line" => l}],
         put_in(n, path, %{"type" => "local_variable_read_node", "name" => t, "line" => l})}
      end
    end)
  end

  # a node's operands in the order Ruby evaluates them, with their place in it
  defp operands(%{"type" => "call_node", "name" => name} = n) do
    # the receiver of a mutating call is where its result goes back to
    recv = if n["receiver"] != nil and not mutator?(name) and not changed_through_reader?(n), do: [{["receiver"], n["receiver"]}], else: []
    recv ++ arg_operands(n)
  end

  defp operands(%{"type" => t} = n) when t in ["super_node", "yield_node"], do: arg_operands(n)
  defp operands(%{"type" => "array_node", "elements" => es}), do: list_operands(es, ["elements"])
  defp operands(%{"type" => "hash_node", "elements" => es}), do: list_operands(es, ["elements"])
  defp operands(%{"parts" => ps}), do: ps |> Enum.with_index() |> Enum.map(fn {p, i} -> {["parts", Access.at(i)], p} end) |> Enum.flat_map(&part_operand/1)

  # `fields.add_field(Field.new(charset))`, where `charset` changes self: a method
  # of the program's that changes its receiver, itself read through a reader
  defp changed_through_reader?(%{"receiver" => %{"type" => "call_node", "name" => reader} = r, "name" => name}) do
    match?(%{^name => %{self: true}}, Process.get(:rubeam_mut, %{})) and not mutator?(reader) and
      through_reader?(r) and not RuBEAM.Mutation.fresh_value?(r)
  end

  defp changed_through_reader?(_), do: false

  defp part_operand({path, %{"type" => "embedded_statements_node", "statements" => %{"type" => "statements_node", "body" => [st]}}}),
    do: [{path ++ ["statements", "body", Access.at(0)], st}]

  defp part_operand({_, %{"type" => "string_node"}}), do: []
  defp part_operand({path, p}), do: [{path, p}]

  defp arg_operands(%{"arguments" => %{"arguments" => args}}) when is_list(args), do: list_operands(args, ["arguments", "arguments"])
  defp arg_operands(_), do: []

  defp list_operands(list, path) do
    list
    |> Enum.with_index()
    |> Enum.flat_map(fn {e, i} ->
      at = path ++ [Access.at(i)]

      case e do
        %{"type" => "keyword_hash_node", "elements" => es} -> list_operands(es, at ++ ["elements"])
        %{"type" => "assoc_node", "key" => k, "value" => v} when is_map(v) ->
          if v["type"] == "implicit_node", do: [{at ++ ["value", "value"], v["value"]}], else: [{at ++ ["key"], k}, {at ++ ["value"], v}]
        %{"type" => t, "expression" => %{} = x} when t == "splat_node" -> [{at ++ ["expression"], x}]
        %{"type" => t, "value" => %{} = x} when t == "assoc_splat_node" -> [{at ++ ["value"], x}]
        %{"type" => t} when t in ["splat_node", "assoc_splat_node", "block_argument_node", "forwarding_arguments_node"] -> []
        _ -> [{at, e}]
      end
    end)
  end

  # reads one of these variables ("__self__": the object's state)
  defp uses_any?(%{"type" => "local_variable_read_node", "name" => x}, names), do: MapSet.member?(names, x)
  defp uses_any?(%{"type" => "def_node"}, _), do: false
  defp uses_any?(%{"type" => t} = n, names) when t in ["self_node", "instance_variable_read_node", "super_node", "forwarding_super_node"],
    do: MapSet.member?(names, "__self__") or uses_in?(n, names)
  defp uses_any?(%{"type" => "call_node", "receiver" => nil} = n, names), do: MapSet.member?(names, "__self__") or uses_in?(n, names)
  defp uses_any?(%{} = n, names), do: uses_in?(n, names)
  defp uses_any?(l, names) when is_list(l), do: Enum.any?(l, &uses_any?(&1, names))
  defp uses_any?(_, _), do: false
  defp uses_in?(n, names), do: Enum.any?(n, fn {_, v} -> (is_map(v) or is_list(v)) and uses_any?(v, names) end)

  defp node("__q__", n, ctx), do: {n["q"], ctx}
  defp node("statements_node", n, ctx), do: c_list(n["body"], ctx, false)
  defp node("parentheses_node", n, ctx), do: c_seq(n["body"], ctx, false)
  defp node("integer_node", n, ctx), do: {n["value"], ctx}
  defp node("float_node", n, ctx), do: {n["value"], ctx}
  defp node("string_node", n, ctx), do: {n["unescaped"], ctx}
  defp node("symbol_node", n, ctx), do: {{:sym, n["unescaped"]}, ctx}
  defp node("true_node", _, ctx), do: {true, ctx}
  defp node("false_node", _, ctx), do: {false, ctx}
  defp node("nil_node", _, ctx), do: {nil, ctx}
  defp node("self_node", _, ctx), do: {self_var(), ctx}
  defp node("implicit_node", n, ctx), do: c(n["value"], ctx)
  defp node("embedded_statements_node", n, ctx), do: c_seq(n["statements"], ctx, false)
  defp node("else_node", n, ctx), do: c_seq(n["statements"], ctx, false)

  defp node(t, n, ctx) when t in ["interpolated_string_node", "interpolated_symbol_node"] do
    {parts, ctx} =
      Enum.map_reduce(n["parts"], ctx, fn
        %{"type" => "string_node", "unescaped" => s}, ctx ->
          {s, ctx}

        p, ctx ->
          {q, ctx} = c(p, ctx)
          {quote(do: RT.to_s(env(), unquote(q))), ctx}
      end)

    s = quote(do: :erlang.iolist_to_binary(unquote(parts)))
    {if(t == "interpolated_symbol_node", do: {:sym, s}, else: s), ctx}
  end

  @array_part 100
  defp node("array_node", n, ctx) do
    {elems, ctx} = Enum.map_reduce(n["elements"], ctx, &c_elem/2)

    cond do
      Enum.any?(elems, &match?({:splat, _}, &1)) ->
        chunks = Enum.map(elems, fn {:splat, q} -> quote(do: RT.splat(env(), unquote(q))); q -> [q] end)
        {quote(do: Enum.concat(unquote(chunks))), ctx}

      # a table with calls in it (marcel's 500 magic numbers): in parts, each a
      # function of its own. A BEAM function has at most 1024 values at a time,
      # and its validator takes minutes over one so large. (Not called here: the
      # Erlang compiler would inline them)
      length(elems) > @array_part and MapSet.size(assigned(n["elements"])) == 0 and literal(n) == :error ->
        parts = elems |> Enum.chunk_every(@array_part) |> Enum.map(&quote(do: fn -> unquote(&1) end))
        {quote(do: RT.array_parts(unquote(parts))), ctx}

      true ->
        {elems, ctx}
    end
  end

  defp node(t, n, ctx) when t in ["hash_node", "keyword_hash_node"] do
    {q, ctx} = c_pairs(n["elements"], ctx)
    {if(distinct_keys?(q), do: pairs_hash(q), else: quote(do: RT.hash(unquote(q)))), ctx}
  end

  defp node("range_node", n, ctx) do
    {l, ctx} = c(n["left"], ctx)
    {r, ctx} = c(n["right"], ctx)
    {{:{}, [], [:range, l, r, n["exclude_end"] == true]}, ctx}
  end

  # --- variables ---------------------------------------------------------
  defp node("local_variable_read_node", %{"name" => name}, ctx) do
    cond do
      not MapSet.member?(ctx.vars, name) -> {nil, ctx}
      # (a parameter that's a vec only where it's indexed in a loop usually
      # arrives as a list: no call then)
      MapSet.member?(ctx.vecs, name) ->
        {quote(do: (case unquote(v(name)) do
                      l when is_list(l) -> l
                      o -> RT.unvec(o)
                    end)), ctx}
      true -> {v(name), ctx}
    end
  end

  defp node("it_local_variable_read_node", _, ctx), do: {v("it"), ctx}

  defp node("local_variable_write_node", %{"name" => name, "value" => val}, ctx) do
    {q, ctx} = c(val, ctx)
    assign(name, q, ctx)
  end

  # `@l += [@l.pop]`: the value changes what the variable holds (see
  # changes_receiver?), so it's the call it stands for, `@l = @l + [@l.pop]`
  defp node(t, %{"value" => %{"type" => vt} = v, "name" => x, "line" => l} = n, ctx)
       when t in ["local_variable_operator_write_node", "instance_variable_operator_write_node"] and
              vt not in ["integer_node", "float_node", "string_node", "local_variable_read_node"] and not is_map_key(n, "__steady") do
    kind = String.replace_suffix(t, "_operator_write_node", "")
    read = %{"type" => kind <> "_read_node", "name" => x, "line" => l}

    if changes_receiver?(%{"receiver" => read, "name" => n["binary_operator"]}, [v]) do
      call = %{"type" => "call_node", "name" => n["binary_operator"], "receiver" => read, "block" => nil, "line" => l,
               "arguments" => %{"type" => "arguments_node", "arguments" => [v], "line" => l}}
      c(%{"type" => kind <> "_write_node", "name" => x, "value" => call, "line" => l}, ctx)
    else
      node(t, Map.put(n, "__steady", true), ctx)
    end
  end

  defp node("local_variable_operator_write_node", n, ctx) do
    cur = %{"type" => "local_variable_read_node", "name" => n["name"], "line" => n["line"]}
    {q, ctx} = c_binop(n["binary_operator"], cur, n["value"], ctx)
    assign(n["name"], q, ctx)
  end

  defp node("local_variable_or_write_node", n, ctx) do
    {cur, _} = node("local_variable_read_node", n, ctx)
    {q, ctx} = c(n["value"], ctx)
    assign(n["name"], quote(do: unquote(cur) || unquote(q)), ctx)
  end

  defp node("local_variable_and_write_node", n, ctx) do
    {cur, _} = node("local_variable_read_node", n, ctx)
    {q, ctx} = c(n["value"], ctx)
    assign(n["name"], quote(do: unquote(cur) && unquote(q)), ctx)
  end

  defp node("multi_write_node", %{"after_rest" => k} = n, ctx) do
    {q, ctx} = c(n["value"], ctx)
    r = tmp()
    ordered = quote(do: RuBEAM.Values.mlhs_order(unquote(r), unquote(length(n["lefts"]) - k), unquote(k)))
    {w, ctx} = node("multi_write_node", n |> Map.delete("after_rest") |> Map.put("value", %{"type" => "__q__", "q" => ordered}), ctx)
    {block([quote(do: unquote(r) = unquote(q)), w, r]), ctx}
  end

  defp node("multi_write_node", n, ctx) do
    # `@a, @b = *args`: destructure into hidden locals, then assign the ivars
    hide = fn
      %{"type" => "instance_variable_target_node", "name" => iv} = t, acc ->
        h = "__mw#{RuBEAM.Fresh.id()}"
        {%{t | "type" => "local_variable_target_node", "name" => h}, acc ++ [{iv, h}]}

      t, acc ->
        {t, acc}
    end

    {lefts, ivs} = Enum.map_reduce(n["lefts"], [], hide)

    {rest, ivs} =
      case n["rest"] do
        %{"expression" => %{} = t} = splat ->
          {t, ivs} = hide.(t, ivs)
          {%{splat | "expression" => t}, ivs}

        other ->
          {other, ivs}
      end

    if ivs != [] do
      {q, ctx} = node("multi_write_node", %{n | "lefts" => lefts, "rest" => rest}, ctx)
      {sets, ctx} = Enum.map_reduce(ivs, ctx, fn {iv, h}, ctx -> set_ivar(iv, v(h), ctx) end)
      r = tmp()
      {block([quote(do: unquote(r) = unquote(q))] ++ sets ++ [r]), ctx}
    else
      c_multi_write(n, ctx)
    end
  end

  # a self-block (instance_exec / class_eval target) may run with a class as
  # self: its ivars are then the class's
  defp node("instance_variable_read_node", %{"name" => name}, %{self_block: true, kind: :instance} = ctx) do
    key = String.to_atom(name)

    {quote do
       case rb_self do
         {:class, _} -> RT.civar(unquote(ctx.main), rb_self, unquote(key))
         _ -> unquote(ivar_read(quote(do: :erlang.map_get(:ivars, rb_self)), key))
       end
     end, ctx}
  end

  defp node("instance_variable_read_node", %{"name" => name}, ctx) do
    if ctx.kind == :instance and not of_classes_too?(ctx),
      do: {ivar_read(quote(do: :erlang.map_get(:ivars, rb_self)), String.to_atom(name)), ctx},
      else: {quote(do: RT.civar(unquote(ctx.main), rb_self, unquote(String.to_atom(name)))), ctx}
  end

  defp node("instance_variable_write_node", %{"__memo" => true} = n, ctx) do
    {q, ctx} = c(n["value"], ctx)
    memo(fn -> set_ivar(n["name"], q, ctx) end)
  end

  defp node("instance_variable_write_node", n, ctx) do
    {q, ctx} = c(n["value"], ctx)
    {w, ctx} = set_ivar(n["name"], q, ctx)

    # a value that can't see the object's state lets the write wait for the
    # ones after it (merge_puts). Said on the variable itself: other methods
    # have one of the same name
    with {:__block__, bm, [{:=, em, [{t, tm, c}, v]}, {:=, _, [{:rb_self, _, _}, {{:., _, [_, :put]}, _, _}]} = put | rest]} <- w,
         true <- ctx.kind == :instance and not sees_self?(ctx, n["value"]) do
      {{:__block__, bm, [{:=, em, [{t, [blind: true] ++ tm, c}, v]}, put | rest]}, ctx}
    else
      _ -> {w, ctx}
    end
  end

  defp node("instance_variable_operator_write_node", n, ctx) do
    cur = %{"type" => "instance_variable_read_node", "name" => n["name"], "line" => n["line"]}
    {q, ctx} = c_binop(n["binary_operator"], cur, n["value"], ctx)
    set_ivar(n["name"], q, ctx)
  end

  # Memoization outside initialize (`@x ||= e`, `@cache[k] ||= e`) reads through
  # without storing: objects are values, and for a pure `e` the result is the same.
  # class-level memoization stores (class state is shared, see RT.civar)
  # (as an or_node, whose branches carry what the value's locals are after it)
  defp node("instance_variable_or_write_node", n, %{kind: kind} = ctx) when kind != :instance do
    read = %{"type" => "instance_variable_read_node", "name" => n["name"], "line" => n["line"]}
    write = %{n | "type" => if(n["__made_once"], do: "__made_once", else: "instance_variable_write_node")}
    node("or_node", %{"type" => "or_node", "left" => read, "right" => write, "line" => n["line"]}, ctx)
  end

  # (made before the lock is taken: what makes it may wait for a thread that asks for it. The first one is kept)
  defp node("__made_once", n, ctx) do
    {q, ctx} = c(n["value"], ctx)
    {cur, _} = node("instance_variable_read_node", n, ctx)
    made = tmp()
    {set, _} = set_ivar(n["name"], made, ctx)
    {block([quote(do: unquote(made) = unquote(q)), quote(do: RuBEAM.Native.Lock.with_lock({:made_once, rb_self, unquote(n["name"])}, fn -> unquote(cur) || unquote(set) end))]), ctx}
  end

  defp node("instance_variable_or_write_node", n, %{init?: false, mut?: false} = ctx) do
    {cur, ctx} = node("instance_variable_read_node", n, ctx)
    {q, ctx} = c(n["value"], ctx)
    # (a holder keeps it)
    {quote(do: unquote(cur) || unquote(memo(fn -> ivar_put_or(n["name"], q, q) end))), ctx}
  end

  # `@x ||= v` is `@x || (@x = v)`, as in Ruby: no write when @x is set (a
  # holder's write is a process dictionary put; Logger#level_override's
  # `@level_override ||= {}` wrote 13 times a request). Compiled as an or_node,
  # whose branches carry self: inside an Elixir `||` a write's new self (or the
  # changes a value like `begin config.middleware = …; … end` makes to self)
  # would be lost
  defp node("instance_variable_or_write_node", n, ctx) do
    if MapSet.member?(assigned(n["value"]), "__self__") do
      l = n["line"]
      read = %{"type" => "instance_variable_read_node", "name" => n["name"], "line" => l}
      write = %{"type" => "instance_variable_write_node", "name" => n["name"], "value" => n["value"], "line" => l, "__memo" => true}
      paren = %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [write]}}
      c(%{"type" => "or_node", "left" => read, "right" => paren, "line" => l}, ctx)
    else
      # `@x ||= v` is `@x || (@x = v)`: no write when @x is set (a holder's
      # write is a process dictionary put: Logger#level_override's
      # `@level_override ||= {}` wrote 13 times a request). The write's new
      # self is carried out of its branch.
      {cur, ctx} = node("instance_variable_read_node", n, ctx)
      {q, ctx} = c(n["value"], ctx)
      {set, ctx} = memo(fn -> set_ivar(n["name"], q, ctx) end)
      {x, r} = {tmp(), tmp()}

      q =
        quote do
          {unquote(r), rb_self} =
            case unquote(cur) do
              unquote(x) when unquote(x) != nil and unquote(x) != false -> {unquote(x), rb_self}
              _ ->
                unquote(r) = unquote(set)
                {unquote(r), rb_self}
            end

          unquote(r)
        end

      {q, ctx}
    end
  end

  defp node("__const_mutate", n, ctx) do
    {aq, _, _} = c_args(n["arguments"], %{ctx | lex: n["__lex"] || ctx.lex})
    {quote(do: RT.const_mutate(env(), unquote(ctx.main), unquote(n["const"]), unquote(n["name"]), unquote(aq))), ctx}
  end

  # --- regexps (Elixir Regex underneath, see RuBEAM.Regexp) ---------------
  defp node("regular_expression_node", n, ctx),
    do: {{:{}, [], [:regex, n["unescaped"], String.replace(n["flags_str"] || "", "o", "")]}, ctx}

  defp node("interpolated_regular_expression_node", n, ctx) do
    {src, ctx} = node("interpolated_string_node", n, ctx)
    {{:{}, [], [:regex, src, String.replace(n["flags_str"] || "", "o", "")]}, ctx}
  end

  defp node("numbered_reference_read_node", %{"number" => k}, ctx), do: {quote(do: RuBEAM.Regexp.last_group(unquote(k))), ctx}
  defp node("back_reference_read_node", %{"name" => name}, ctx), do: {quote(do: RuBEAM.Regexp.last_ref(unquote(name))), ctx}
  defp node("global_variable_read_node", %{"name" => "$~"}, ctx), do: {quote(do: RuBEAM.Regexp.last()), ctx}

  # the few globals that are constants in practice (read-only here)
  defp node("global_variable_read_node", %{"name" => g}, ctx) when g in ["$stdout", "$stderr", "$stdin", "$,", "$/", "$;"],
    do: {Macro.escape(RuBEAM.Values.special_global(g)), ctx}

  # (there's no -d)
  defp node("global_variable_read_node", %{"name" => "$DEBUG"}, ctx), do: {false, ctx}
  defp node("global_variable_read_node", %{"name" => "$VERBOSE"}, ctx), do: {quote(do: Values.special_global("$VERBOSE")), ctx}

  # $LOAD_PATH: the directories the program was compiled with. A change
  # (`$LOAD_PATH.unshift(lib)`, Rails::Application) is kept and seen by later
  # reads; the program stays what was compiled, so a `require` of a file it
  # doesn't hold still raises LoadError
  # $0: the script being run, as `__FILE__` names it (`if $0 == __FILE__`)
  defp node("global_variable_read_node", %{"name" => "$$"}, ctx), do: {quote(do: List.to_integer(:os.getpid())), ctx}
  defp node("global_variable_read_node", %{"name" => "$?"}, ctx), do: {quote(do: RuBEAM.Command.last_status()), ctx}
  defp node("global_variable_read_node", %{"name" => "$*"}, ctx), do: {quote(do: RT.argv()), ctx}
  defp node("global_variable_read_node", %{"name" => g}, ctx) when g in ["$0", "$PROGRAM_NAME"],
    do: {quote(do: :persistent_term.get(:rubeam_program_name, "-")), ctx}

  defp node("global_variable_read_node", %{"name" => g}, ctx) when g in ["$LOAD_PATH", "$:", "$-I"],
    do: {quote(do: :persistent_term.get(:rubeam_load_path, [])), ctx}

  defp node("global_variable_write_node", %{"name" => "$VERBOSE", "value" => v}, ctx) do
    {q, ctx} = c(v, ctx)
    {quote(do: Values.set_verbose(unquote(q))), ctx}
  end

  defp node(t, _n, ctx) when t in ~w(global_variable_read_node global_variable_write_node global_variable_operator_write_node),
    do: {quote(do: RT.raise_error("NameError", "global variables don't exist in RuBEAM; pass values explicitly")), ctx}

  # class-level state (`@@x`, mattr_accessor: see RuBEAM.Lower)
  defp node("__cvar_get", %{"owner" => o, "name" => v}, ctx),
    do: {quote(do: RT.civar(unquote(ctx.main), unquote(cvar_class(o, v, ctx)), unquote(String.to_atom(v)))), ctx}

  defp node("__cvar_set", %{"owner" => o, "name" => v, "value" => val}, ctx) do
    {q, ctx} = c(val, ctx)
    {quote(do: RT.set_civar(unquote(ctx.main), unquote(cvar_class(o, v, ctx)), unquote(String.to_atom(v)), unquote(q))), ctx}
  end

  defp node("__tvar_get", %{"owner" => o, "name" => v}, ctx),
    do: {quote(do: RT.tvar(unquote(ctx.main), unquote(o), unquote(v))), ctx}

  defp node("__tvar_set", %{"owner" => o, "name" => v, "value" => val}, ctx) do
    {q, ctx} = c(val, ctx)
    {quote(do: RT.set_tvar(unquote(o), unquote(v), unquote(q))), ctx}
  end

  defp node(t, _n, ctx) when t in ~w(class_variable_read_node class_variable_write_node class_variable_operator_write_node),
    do: {quote(do: RT.raise_error("NameError", "class variables don't exist in RuBEAM (they're shared mutable state)")), ctx}

  # --- constants ---------------------------------------------------------
  defp node("constant_read_node", %{"name" => name}, ctx), do: {const_value(resolve_const(name, ctx), ctx), ctx}

  # a statement from a module body, run at load time in its lexical scope
  # a statement of a class/module body runs at load time with self = the class
  # a class definition runs here: `Super.inherited(Sub)` (before the body's
  # statements, as in Ruby), then it's among Super's subclasses
  # (a hook the superclass defines further down the same file doesn't exist
  # yet: `class Current < Migration` above Migration's `def self.inherited`)
  defp node("__class_mark", %{"name" => name} = n, ctx) do
    sup = ctx.classes[name].sup
    hook = ctx.classes[sup] && ctx.classes[sup].smethods["inherited"]
    later? = is_map(hook) and is_integer(hook["line"]) and is_integer(n["line"]) and
               div(hook["line"], 1_000_000) == div(n["line"], 1_000_000) and hook["line"] > n["line"]

    if later?,
      do: {quote(do: RT.class_defined(env(), nil, unquote(name))), ctx},
      else: {quote(do: RT.class_defined(env(), unquote(sup), unquote(name))), ctx}
  end

  defp node("__module_stmt", %{"stmt" => st} = n, ctx) do
    lex = n["__lex"] || ctx.lex

    case lex do
      [owner | _] when is_map_key(ctx.classes, owner) ->
        # spliced from a concern's included block: its constants resolve there first
        clex = (n["__clex"] || []) ++ lex
        {q, _} = c(st, %{ctx | lex: clex, kind: :class, class: owner, module: ctx.classes[owner].mod, method: nil})
        {quote(do: (fn rb_self -> _ = rb_self; unquote(q) end).({:class, unquote(owner)})), ctx}

      _ ->
        {q, _} = c(st, %{ctx | lex: lex})
        {q, ctx}
    end
  end

  defp node("constant_write_node", %{"name" => name} = n, ctx)
       when ctx.method == nil and ctx.kind == :main and not is_map_key(n, "__forced") do
    if Process.get({:rubeam_flag, {:lazy_const, name}}),
      do: {quote(do: RT.const_force(unquote(ctx.main), unquote(name))), ctx},
      else: node("constant_write_node", Map.put(n, "__forced", true), ctx)
  end

  defp node("constant_write_node", %{"name" => name, "value" => val} = n, ctx) do
    if ctx.method, do: unsupported(n, "constant assignment in a method")

    lex = n["__lex"]

    {q, ctx} =
      if lex not in [nil, []] and is_map_key(ctx.classes, hd(lex)) do
        {const_init(val, lex, ctx), ctx}
      else
        # (`G = (g = 3; -> { g })`: g is there after it)
        {q, after_it} = c(val, %{ctx | lex: lex || ctx.lex})
        {q, %{ctx | vars: after_it.vars}}
      end

    {if(n["__published"], do: quote(do: RT.const_published(unquote(ctx.main), unquote(name))), else: quote(do: RT.const_set(unquote(ctx.main), unquote(name), unquote(q)))), ctx}
  end

  # (see Namespaces.constants_now)
  defp node("__const_now", %{"name" => name} = n, ctx) do
    {q, ctx} = c(n["value"], ctx)
    t = tmp()
    {block([quote(do: unquote(t) = unquote(q)), quote(do: RT.put_const(unquote(ctx.main), unquote(if(ctx.kind == :class, do: ctx.class <> "::" <> name, else: name)), unquote(t))), t]), ctx}
  end

  # `ActiveStorage::VIPS_AVAILABLE = true` inside begin or if
  defp node("constant_path_write_node", %{"target" => %{"parent" => parent, "name" => name}} = n, ctx) do
    owner = if parent, do: const_path(parent, ctx), else: ""

    if owner == nil or ctx.method != nil,
      do: unsupported(n, "constant assignment in #{if ctx.method, do: "a method", else: "a computed module"}"),
      else: node("constant_write_node", %{"name" => if(owner == "", do: name, else: owner <> "::" <> name), "value" => n["value"], "line" => n["line"], "__lex" => ctx.lex, "__forced" => true}, ctx)
  end

  defp node("constant_path_node", n, ctx) do
    case {n["parent"], n["name"]} do
      {%{"name" => "Math"}, "PI"} -> {:math.pi(), ctx}
      {%{"name" => "Math"}, "E"} -> {:math.exp(1), ctx}
      {%{"name" => "Process"}, "CLOCK_MONOTONIC"} -> {{:sym, "CLOCK_MONOTONIC"}, ctx}
      # an encoding is its canonical name: Encoding::SJIS -> :"Shift_JIS" (prints as Shift_JIS)
      {%{"name" => "Encoding"}, enc} -> {Macro.escape(RuBEAM.Encoding.constant(enc)), ctx}
      {parent, name} ->
        # `Type::Binary::Data` where `Binary = ActiveModel::Type::Binary`: a
        # constant holding a class, whose constants are looked up in that class
        case if(through_alias?(parent, ctx), do: nil, else: const_path(n, ctx)) do
          # `self.class::LOCK_CLAUSES`: looked up at run time, in the class and its ancestors
          nil when parent != nil ->
            {pq, ctx} = c(parent, ctx)
            {quote(do: RT.call(env(), unquote(pq), "const_get", [unquote(name)], nil, nil)), ctx}

          nil ->
            unsupported(n, "dynamic constant path")

          path ->
            {const_value(path, ctx), ctx}
        end
    end
  end

  # --- control flow -------------------------------------------------------
  defp node("if_node", n, ctx), do: c_if(n["predicate"], n["statements"], n["subsequent"], ctx, false)
  defp node("unless_node", n, ctx), do: c_if(n["predicate"], n["else_clause"], n["statements"], ctx, false)
  defp node("case_node", n, ctx) do
    case case_as_if(n) do
      nil -> c_case(n, ctx, false)
      n2 -> c(n2, ctx)
    end
  end

  defp node("while_node", n, ctx), do: c_while(n, ctx, false)
  defp node("until_node", n, ctx), do: c_while(n, ctx, true)
  defp node("for_node", n, ctx), do: c_for(n, ctx)

  # `a && (x = …)` / `a || b.mutate!`: the right side rebinds variables, so it
  # compiles as the equivalent `if`, which threads them through both branches
  defp node(t, n, ctx) when t in ["and_node", "or_node"] and is_map_key(n, "right") and not is_map_key(n, "__plain") do
    if MapSet.size(assigned(n["right"])) > 0 do
      line = n["line"]
      tmpv = "__#{t}_#{RuBEAM.Fresh.id()}"
      read = %{"type" => "local_variable_read_node", "name" => tmpv, "line" => line}
      stmts = fn x -> %{"type" => "statements_node", "body" => [x], "line" => line} end
      pred = %{"type" => "local_variable_write_node", "name" => tmpv, "value" => n["left"], "line" => line}

      {yes, no} = if t == "and_node", do: {n["right"], read}, else: {read, n["right"]}
      c_if(pred, stmts.(yes), %{"type" => "else_node", "statements" => stmts.(no), "line" => line}, ctx, false)
    else
      node(t, Map.put(n, "__plain", true), ctx)
    end
  end

  defp node("and_node", n, ctx) do
    {l, ctx} = c(n["left"], ctx)
    {r, _} = c(n["right"], ctx)
    {quote(do: unquote(l) && unquote(r)), ctx}
  end

  defp node("or_node", n, ctx) do
    {l, ctx} = c(n["left"], ctx)
    {r, _} = c(n["right"], ctx)
    {quote(do: unquote(l) || unquote(r)), ctx}
  end

  defp node("return_node", n, ctx) do
    if ctx.ret_tag == nil, do: unsupported(n, "top-level return")
    {q, ctx} = c_args_value(n["arguments"], ctx)
    flag(ctx.ret_tag)
    # (from a block with another self: the method's, and what it hands back, as they were
    # when the block was made)
    {me, conv} = ctx.ret_outer || {self_var(), ctx.mconv}
    # (an argument that the loops around build in reverse goes back in its order)
    turned = for x <- ctx.rev, Enum.any?(List.wrap(conv), &(&1 == v(x) or (match?({{:., _, [_, :post_out]}, _, _}, &1) and has_var?(&1, v(x))))), do: rev_q(x)
    q = if conv, do: block([quote(do: rb_ret_v = unquote(q))] ++ turned ++ [quote(do: {rb_ret_v, unquote(me), unquote(conv)})]), else: q
    q =
      cond do
        # (a lambda run on another self hands that back too)
        ctx.ret_self -> quote(do: (rb_ret_v = unquote(q); {rb_ret_v, unquote(me)}))
        # initialize's value is the object, as `return set(x)` leaves it
        ctx.ret_init -> quote(do: (_ = unquote(q); unquote(me)))
        true -> q
      end

    {quote(do: throw({:rb_ret, unquote(ctx.ret_tag), unquote(q)})), ctx}
  end

  defp node("next_node", n, ctx) do
    {q, ctx} = c_args_value(n["arguments"], ctx)

    cond do
      ctx.in_block and ctx.loop == nil ->
        flag({:next, ctx.block_tag})
        # (the value first: it may change what's stored)
        t = tmp()
        {block([quote(do: unquote(t) = unquote(q))] ++ store_box(ctx) ++ [quote(do: throw({:rubeam_next, unquote(t), nil}))]), ctx}

      ctx.self_block and ctx.loop == nil ->
        flag({:snext, ctx.block_tag})
        t = tmp()
        {block([quote(do: unquote(t) = unquote(q))] ++ store_box(ctx) ++ [quote(do: throw({:rb_snext, unquote(ctx.block_tag), {unquote(t), rb_self}}))]), ctx}

      ctx.loop ->
        flag({:wnext, ctx.loop.tag})
        {quote(do: throw({:rb_wnext, unquote(ctx.loop.tag), unquote(tup_vars(ctx.loop.names))})), ctx}

      true ->
        unsupported(n, "next outside a block or loop")
    end
  end

  defp node("break_node", n, ctx) do
    {q, ctx} = c_args_value(n["arguments"], ctx)

    cond do
      ctx.loop ->
        flag({:wbreak, ctx.loop.tag})
        {quote(do: throw({:rb_wbreak, unquote(ctx.loop.tag), unquote(q), unquote(tup_vars(ctx.loop.names))})), ctx}

      ctx.in_block ->
        flag({:break, ctx.block_tag})
        t = tmp()
        {block([quote(do: unquote(t) = unquote(q))] ++ store_box(ctx) ++ [quote(do: throw({:rubeam_break, unquote(ctx.block_tag), unquote(t), nil}))]), ctx}

      # the block as instance_exec runs it: what it changed in self would be lost.
      # (The same block called with `yield` breaks as usual)
      ctx.self_block ->
        {quote(do: RT.raise_error("NotImplementedError", "`break` in a block run by instance_eval or instance_exec isn't supported by RuBEAM: use `next`")), ctx}

      true ->
        unsupported(n, "break outside a block or loop")
    end
  end

  defp node("begin_node", n, ctx), do: c_begin(n, ctx)

  defp node("rescue_modifier_node", n, ctx) do
    {e, ctx} = c(n["expression"], ctx)
    {r, ctx} = c(n["rescue_expression"], ctx)

    {quote do
       try do
         unquote(e)
       rescue
         err ->
           Process.delete(:rubeam_err_line)

           if RT.exc_match?(env(), RuBEAM.Interpreter.to_exception(err), ["StandardError"]),
             do: unquote(r),
             else: reraise(err, __STACKTRACE__)
       end
     end, ctx}
  end

  # --- definitions in expression position -----------------------------------
  defp node("def_node", n, ctx) do
    if ctx.method == nil and ctx.kind == :main and Map.has_key?(ctx.top, n["name"]),
      do: {{:sym, n["name"]}, ctx},
      else: unsupported(n, "nested def")
  end

  defp node("class_node", n, ctx) do
    if Map.has_key?(ctx.classes, n["name"]) do
      msg = "class #{n["name"]} is already defined, and #{RuBEAM.Loader.location("line", n["line"])} reopens it inside a block, a method or a condition: do it at the top level (or in the class's own file)"
      {quote(do: RT.raise_error("ImmutableError", unquote(msg))), ctx}
    else
      unsupported(n, "class definition outside the top level")
    end
  end

  defp node("module_node", n, ctx) do
    at = RuBEAM.Loader.location("line", n["line"])
    msg = "module #{Namespaces.path_name(n["constant_path"]) || n["name"]} (#{at}): a module defined inside a block or method isn't supported; define it outside"
    {quote(do: RT.raise_error("NotImplementedError", unquote(msg))), ctx}
  end

  defp node("lambda_node", n, ctx), do: c_block(n, ctx, true)

  # --- calls -------------------------------------------------------------
  # `` `cmd` `` and `%x{cmd}`: the command's output, run by sh as CRuby does
  defp node("x_string_node", %{"command" => cmd}, ctx) do
    {q, ctx} = c(cmd, ctx)
    {quote(do: RT.backtick(unquote(q))), ctx}
  end

  # native shims (RuBEAM.Native): `__native__(:Mod, :fun, args...)`
  # the sentinels of hoisted defaults (Desugar): never a method, so never dispatched
  # (in a Hash subclass's method a receiverless call would look up self's class)
  # (`x.send(:name)`, a private method too: see RuBEAM.Sent)
  defp node("call_node", %{"__sent" => true, "name" => m} = n, ctx) do
    {q, out} = node("call_node", Map.delete(n, "__sent"), %{ctx | hidden: Map.drop(ctx.hidden, [m, {:s, m}])})
    {q, %{out | hidden: ctx.hidden}}
  end

  defp node("call_node", %{"receiver" => nil, "name" => "__rubeam_undef", "arguments" => nil}, ctx),
    do: {:__rubeam_undef__, ctx}

  # the program, for a native that has no object to find it by: `__native__(:Scopes, :keep, __rubeam_env, …)`
  defp node("call_node", %{"receiver" => nil, "name" => "__rubeam_env", "arguments" => nil}, ctx), do: {quote(do: env()), ctx}

  # (RuBEAM.Frozen: a call that changes a frozen literal)
  defp node("call_node", %{"receiver" => nil, "name" => "__rubeam_frozen", "arguments" => %{"arguments" => [x, %{"unescaped" => m}]}}, ctx) do
    {x, ctx} = c(x, ctx)
    {quote(do: RT.frozen_error(env(), unquote(x), unquote(m))), ctx}
  end

  defp node("call_node", %{"receiver" => nil, "name" => "__rubeam_undef?", "arguments" => %{"arguments" => [x]}}, ctx) do
    {x, ctx} = c(x, ctx)
    {quote(do: unquote(x) === :__rubeam_undef__), ctx}
  end

  # a class_attribute's box, from self up to the class that defined it (Lower)
  defp node("call_node", %{"receiver" => nil, "name" => "__rubeam_ca", "arguments" => %{"arguments" => [k, box, owner]}}, ctx) do
    {kq, ctx} = c(k, ctx)
    {quote(do: RT.class_attr(unquote(ctx.main), unquote(kq), unquote(String.to_atom(box["unescaped"] || box["value"])), unquote(owner["unescaped"]), env())), ctx}
  end

  defp node("call_node", %{"receiver" => nil, "name" => "__native__", "block" => nil} = n, ctx) do
    {aq, nil, ctx} = c_args(n["arguments"], ctx)

    # (`data.to_s`: a SafeBuffer's is itself, and a native takes its text)
    aq =
      if is_list(aq) and length(aq) == length(n["arguments"]["arguments"]) do
        Enum.zip_with(aq, n["arguments"]["arguments"], fn
          q, %{"type" => "call_node", "name" => "to_s", "arguments" => nil} -> quote(do: RT.plain_string(unquote(q)))
          q, _ -> q
        end)
      else
        aq
      end

    with [{:sym, mod}, {:sym, fun} | rest] when is_binary(mod) and is_binary(fun) <- aq,
         {m, f} <- RuBEAM.Native.target(mod, fun, length(rest)) do
      {quote(do: unquote(m).unquote(f)(unquote_splicing(rest))), ctx}
    else
      _ -> {quote(do: RuBEAM.Native.call(unquote(aq))), ctx}
    end
  end

  defp node("call_node", %{"name" => n, "block" => nil} = c, %{quiet: true} = ctx) when n in ["=~", "!~", "===", "match"] and not is_map_key(c, "__loud") do
    case quiet_match(c, ctx) do
      {side, _} -> c_quiet(c, side, false, ctx)
      nil -> node("call_node", Map.put(c, "__loud", true), ctx)
    end
  end

  # `/\A[a-z]+\z/.match?(name)`, `name.match?(/x/)`: a regexp literal tested,
  # run without building match data (Regexp#match? is sealed; String#match?
  # with a Regexp too, as the receiver is checked to be a String)
  defp node("call_node", %{"name" => "match?", "block" => nil, "receiver" => %{"type" => "regular_expression_node"} = re,
                           "arguments" => %{"arguments" => [arg]}}, ctx)
       when arg != nil and :erlang.map_get("type", arg) not in ["splat_node", "keyword_hash_node", "block_argument_node"] do
    {rq, ctx} = c(re, ctx)
    {aq, ctx} = c(arg, ctx)
    {quote(do: RuBEAM.Regexp.match_p(unquote(rq), unquote(aq), env())), ctx}
  end

  defp node("call_node", %{"name" => "match?", "block" => nil, "receiver" => recv,
                           "arguments" => %{"arguments" => [%{"type" => "regular_expression_node"} = re]}}, ctx)
       when recv != nil do
    {sq, ctx} = c(recv, ctx)
    {rq, ctx} = c(re, ctx)
    s = tmp()

    {quote do
       case unquote(sq) do
         unquote(s) when is_binary(unquote(s)) -> RuBEAM.Regexp.match_p(unquote(rq), unquote(s), env())
         unquote(s) -> RT.call(env(), unquote(s), :match?, "match?", [unquote(rq)], nil, nil)
       end
     end, ctx}
  end

  # `x.respond_to?(:name)`: answered from one MethodCache entry for the class
  # and name (RT.respond_to), not by dispatching respond_to? first
  defp node("call_node", %{"name" => "respond_to?", "block" => nil, "receiver" => recv,
                           "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => name}]}}, ctx)
       when recv != nil and is_binary(name) do
    {sq, ctx} = c(recv, ctx)
    {quote(do: RT.respond_to(env(), unquote(sq), unquote(name), unquote(Macro.escape(core_answers(ctx, name))))), ctx}
  end

  # `x.items << a << b`: each add is one of its own (see Mutation.chain_of_adds), its arguments
  # hoisted for it alone
  defp node("call_node", %{"name" => m, "block" => nil, "receiver" => %{"type" => "call_node", "name" => m2, "block" => nil}} = n, ctx)
       when m in @adds and m2 in @adds and not is_map_key(n, "__plain_chain") do
    case RuBEAM.Mutation.chain_of_adds(n, &read_again?(&1, ctx)) do
      nil -> n |> Map.merge(%{"__plain_chain" => true, "__adds" => true}) |> RuBEAM.Desugar.run() |> c(ctx)
      rewritten -> c(rewritten, ctx)
    end
  end

  # Arguments that rebind variables (`p c.pop!, c.pop!`) are hoisted into
  # temporaries in order: Elixir doesn't share bindings between sibling args.
  # One that changes self is too when the call is on self (`via(name)`, where
  # `name` is `@name ||= …`): the call would take self as it was before.
  defp node("call_node", %{"arguments" => %{"arguments" => [_ | _] = args}} = n, ctx)
       when not is_map_key(n, "__hoisted") do
    n = Map.put(n, "__hoisted", true)

    if hoist_args?(n, args) do
      {writes, reads} = hoist_args(args)
      c_list(writes ++ [put_in(n, ["arguments", "arguments"], reads)], ctx, false)
    else
      node("call_node", n, ctx)
    end
  end

  # bare instance_eval/instance_exec act on self (and may rebind it)
  # `x.instance_exec { … }`: the block is there to run with x as self (self_block?)
  @with_self ~w(instance_eval instance_exec class_eval class_exec module_eval module_exec)
  defp node("call_node", %{"name" => n, "block" => %{"type" => "block_node"} = b} = call, ctx) when n in @with_self and not is_map_key(b, "__with_self"),
    do: node("call_node", %{call | "block" => Map.put(b, "__with_self", true)}, ctx)

  defp node("call_node", %{"receiver" => nil, "name" => n} = call, ctx) when n in ["instance_eval", "instance_exec", "instance_variable_set", "remove_instance_variable"],
    do: node("call_node", %{call | "receiver" => %{"type" => "self_node", "line" => call["line"]}}, ctx)

  defp node("__adds_on", %{"value" => r, "place" => to, "after" => true}, ctx) do
    {rq, ctx} = c(r, ctx)
    {tq, ctx} = c(gently(to), ctx)
    {quote(do: RT.adds_on_still?(unquote(rq), unquote(tq))), ctx}
  end

  defp node("__adds_on", %{"value" => r, "place" => %{"type" => t} = to}, ctx) do
    {rq, ctx} = c(r, ctx)
    {tq, ctx} = c(to, ctx)
    same = quote(do: unquote(rq) === unquote(tq))

    if t == "call_node" do
      {kept, ctx} = kept_places(to, ctx)
      tests = [quote(do: RT.adds_to?(unquote(rq))) | kept] ++ [same]
      {Enum.reduce(Enum.reverse(tests), fn t, rest -> quote(do: unquote(t) and unquote(rest)) end), ctx}
    else
      {same, ctx}
    end
  end

  # (x is asked for only when the add changed what the one before it returned)
  defp node("__adds_kept", %{"value" => r, "changed" => t, "place" => to, "name" => name}, ctx) do
    {rq, ctx} = c(r, ctx)
    {tq, ctx} = c(t, ctx)
    {xq, _} = c(gently(to), ctx)
    kept = quote(do: RT.adds_kept!(env(), unquote(rq), unquote(xq), unquote(name)))

    # (a reader that computes what it gives: whether r is that isn't known)
    kept =
      if to["type"] == "call_node" do
        {tests, _} = kept_places(gently(to), ctx)
        Enum.reduce(Enum.reverse(tests), kept, fn t, rest -> quote(do: if(unquote(t), do: unquote(rest), else: RT.adds_lost!(unquote(rq), unquote(name)))) end)
      else
        kept
      end

    {quote(do: unquote(rq) === unquote(tq) or unquote(kept)), ctx}
  end

  # `ENV["HOME"]`, `ENV.fetch("PORT", 80)`: one variable is asked for by its name,
  # as making ENV's hash reads all of them (130 us). ENV's own method answers when it
  # isn't set and there's a block, or a KeyError to raise.
  defp node("call_node", %{"name" => m, "receiver" => %{"type" => "constant_read_node", "name" => "ENV"},
              "arguments" => %{"arguments" => [%{"type" => "string_node"} = k | rest]}} = n, ctx)
       when m in ["[]", "fetch", "key?", "has_key?", "include?"] and not is_map_key(n, "__env_unset") do
    plain? = rest == [] or match?([%{"type" => t}] when t in ~w(string_node integer_node nil_node true_node false_node symbol_node), rest)

    if plain? and not MapSet.member?(ctx.consts, "ENV") and not binds_outside?(n["block"]) do
      {kq, _} = c(k, ctx)
      {unset, _} =
        case {m, rest} do
          {"[]", []} -> {nil, ctx}
          {"fetch", [default]} when :erlang.map_get("block", n) == nil -> c(default, ctx)
          {"fetch", _} -> c(Map.put(n, "__env_unset", true), ctx)
          {_, []} -> {false, ctx}
          _ -> c(Map.put(n, "__env_unset", true), ctx)
        end

      x = tmp()
      set = if m in ["[]", "fetch"], do: x, else: true
      {quote(do: (case System.get_env(unquote(kq)) do nil -> unquote(unset); unquote(x) -> (_ = unquote(x); unquote(set)) end)), ctx}
    else
      c(Map.put(n, "__env_unset", true), ctx)
    end
  end

  # `I18n.load_path << x` / `cfg.items << x`: get, mutate, set back through the
  # `attr=` setter (Swift's computed-property write-back), when there is one
  defp node("call_node", %{"name" => m, "receiver" => %{"type" => "call_node", "name" => attr} = r} = n, ctx)
       when not is_map_key(n, "__attr_chained") and attr != "[]" do
    rr = r["receiver"]

    if RuBEAM.Mutation.mutator?(m) and written_back?(r, ctx) do
      l = n["line"]
      u = RuBEAM.Fresh.id()
      {t, res} = {"__at#{u}", "__ar#{u}"}
      w = fn name, val -> %{"type" => "local_variable_write_node", "name" => name, "value" => val, "line" => l} end
      rd = fn name -> %{"type" => "local_variable_read_node", "name" => name, "line" => l} end

      # a variable's object may be of a class with a plain reader of that name:
      # stored the way any reader's value is, or an error
      back = fn set ->
        if rr != nil and rr["type"] in ~w(local_variable_read_node instance_variable_read_node) do
          {rq, _} = c(rr, ctx)
          test = %{"type" => "__q__", "q" => quote(do: RT.writer?(env(), unquote(rq), unquote(attr)))}
          through = %{"type" => "__q__", "q" => quote(do: RT.back_through(env(), unquote(rq), unquote(attr), unquote(v(t)), unquote(m)))}
          stored = %{"type" => String.replace(rr["type"], "_read_", "_write_"), "name" => rr["name"], "value" => through, "line" => l}
          otherwise = %{"type" => "else_node", "line" => l, "statements" => %{"type" => "statements_node", "body" => [stored], "line" => l}}

          %{"type" => "if_node", "predicate" => test, "subsequent" => otherwise, "line" => l,
            "statements" => %{"type" => "statements_node", "body" => [set], "line" => l}}
        else
          set
        end
      end

      stmts = [
        w.(t, r),
        w.(res, Map.merge(n, %{"receiver" => rd.(t), "__attr_chained" => true})),
        back.(%{"type" => "call_node", "receiver" => rr, "name" => attr <> "=", "block" => nil, "line" => l,
          "arguments" => %{"type" => "arguments_node", "arguments" => [rd.(t)], "line" => l}}),
        rd.(res)
      ]

      c(%{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "body" => stmts, "line" => l}}, ctx)
    else
      node("call_node", Map.put(n, "__attr_chained", true), ctx)
    end
  end

  defp node("call_node", %{"receiver" => %{"type" => "call_node", "name" => "[]"}} = n, ctx)
       when not is_map_key(n, "__chained") do
    case RuBEAM.Mutation.index_chain(n) do
      nil -> node("call_node", Map.put(n, "__chained", true), ctx)
      rewritten -> c(rewritten, ctx)
    end
  end

  # `acc << x` on a loop's reversed accumulator (see c_while), when a user class
  # also defines a mutating `<<`: prepend for lists, the user method otherwise
  # a method name some class defines as mutating, called on a value that is
  # statically a builtin (literal or inferred type): compiled as the builtin call
  # (so `%w(a b).each { … }` still becomes a loop that threads outer variables)
  # a bare call to a name some class defines as mutating (`puts`, when a StringIO
  # class defines puts), where no user method is in scope: Kernel's
  defp node("call_node", %{"name" => name, "receiver" => nil} = n, ctx)
       when is_map_key(ctx.mut, name) and not is_map_key(n, "__builtin_recv") do
    user? =
      Map.has_key?(ctx.top, name) or
        (ctx.class != nil and ctx.kind == :instance and find_method(ctx, ctx.class, name) != nil) or
        (ctx.class != nil and ctx.kind == :class and find_method(ctx, ctx.class, name, :smethods) != nil) or
        (ctx.class != nil and ctx.kind == :instance and ctx.classes[ctx.class] != nil and ctx.classes[ctx.class].module?)

    node("call_node", Map.put(n, "__builtin_recv", not user? and (name in @kernel_names or name in @kernel or name in ["send", "public_send", "__send__"])), ctx)
  end

  # (a class with a `send` of its own that changes it, REXML's functions: every other object's
  # is Object's still, and RT.mutating looks at the object)
  defp node("call_node", %{"name" => name, "receiver" => r} = n, ctx)
       when name in ["send", "public_send", "__send__"] and is_map_key(ctx.mut, name) and r != nil and not is_map_key(n, "__builtin_recv"),
       do: node("call_node", Map.put(n, "__builtin_recv", true), ctx)

  defp node("call_node", %{"name" => name, "receiver" => r} = n, ctx)
       when is_map_key(ctx.mut, name) and r != nil and not is_map_key(n, "__builtin_recv") and
              not is_map_key(n, "__plain_chain") and not is_map_key(n, "__chained") do
    # (an iterator block that rebinds outer variables compiles to a loop either way)
    if (ty(r, ctx) in [:array, :hash, :str, :int, :float, :sym] or iter_loop?(n, ctx)) and not rev_append?(n, ctx.rev) and
         not MapSet.member?(ctx.ext_names, name),
      do: node("call_node", Map.put(n, "__builtin_recv", true), ctx),
      else: node("call_node", Map.put(n, "__builtin_recv", false), ctx)
  end

  # `@listeners&.each { … }` with a mutating method: `if @listeners != nil then
  # @listeners.each { … } end` (an `if` carries the rebinding out of its branch)
  defp node("call_node", %{"name" => name, "safe_navigation" => true, "receiver" => %{"type" => rt} = r} = n, ctx)
       when is_map_key(ctx.mut, name) and
              rt in ["local_variable_read_node", "instance_variable_read_node", "self_node", "class_variable_read_node"] do
    l = n["line"]
    test = %{"type" => "call_node", "name" => "!=", "receiver" => r, "block" => nil, "line" => l,
             "arguments" => %{"type" => "arguments_node", "arguments" => [%{"type" => "nil_node", "line" => l}], "line" => l}}

    node("if_node", %{"type" => "if_node", "line" => l, "predicate" => test,
                      "statements" => %{"type" => "statements_node", "body" => [Map.delete(n, "safe_navigation")], "line" => l},
                      "subsequent" => nil}, ctx)
  end

  # `intent.budget&.expired?`: the same, with the receiver evaluated once
  defp node("call_node", %{"name" => name, "safe_navigation" => true, "receiver" => r} = n, ctx)
       when is_map_key(ctx.mut, name) and r != nil and not is_map_key(n, "__recv"),
       do: safe_call(n, r, ctx)

  # `o&.go(i += 1)`: the `if` carries i out too
  defp node("call_node", %{"safe_navigation" => true, "receiver" => r, "arguments" => %{"arguments" => args}} = n, ctx)
       when r != nil and not is_map_key(n, "__recv") and not is_map_key(n, "__sn") do
    if MapSet.size(assigned(args)) > 0,
      do: safe_call(n, r, ctx),
      else: node("call_node", Map.put(n, "__sn", true), ctx)
  end

  defp node("call_node", %{"name" => name} = n, ctx)
       when is_map_key(ctx.mut, name) and (not is_map_key(n, "__builtin_recv") or :erlang.map_get("__builtin_recv", n) != true) do
    if rev_append?(n, ctx.rev) do
      var = v(n["receiver"]["name"])
      # the argument is evaluated first, outside the branch: it may rebind variables
      {[aq], _, ctx} = c_args(n["arguments"], ctx)
      {arg, new} = {tmp(), tmp()}

      {quote do
         unquote(arg) = unquote(aq)

         unquote(var) =
           if is_list(unquote(var)) do
             [unquote(arg) | unquote(var)]
           else
             {_, unquote(new), _} = RT.mcall(env(), unquote(var), unquote(name), [unquote(arg)], nil, nil, [])
             unquote(new)
           end
       end, ctx}
    else
      if typed_read?(n, ctx), do: c_typed_ivar_call(n, ctx), else: c_mut_call(n, ctx)
    end
  end
  defp node("call_node", %{"receiver" => nil} = n, ctx), do: c_self_call(n, ctx)

  defp node("call_node", n, ctx) do
    if mutator?(n["name"]), do: c_mutating(n, ctx), else: c_send(n, ctx)
  end

  # defined?(...): decided at compile time where the program is closed, at run
  # time for instance variables, blocks and methods on a receiver
  defp node("defined_node", %{"value" => %{"type" => "parentheses_node", "body" => %{"body" => [inner]}}} = n, ctx),
    do: node("defined_node", %{n | "value" => inner}, ctx)

  defp node("defined_node", %{"value" => v}, ctx) do
    case v["type"] do
      "instance_variable_read_node" ->
        key = String.to_atom(v["name"])

        obj = quote(do: if(RuBEAM.Holder.key?(:erlang.map_get(:ivars, rb_self), unquote(key)), do: "instance-variable"))
        class = quote(do: if(RT.civar?(unquote(ctx.main), rb_self, unquote(key)), do: "instance-variable"))

        cond do
          ctx.kind != :instance or of_classes_too?(ctx) -> {class, ctx}
          # (a self-block may run with a class as self, see instance_variable_read_node)
          ctx.self_block == true -> {quote(do: case(rb_self, do: ({:class, _} -> unquote(class); _ -> unquote(obj)))), ctx}
          true -> {obj, ctx}
        end

      "local_variable_read_node" ->
        {if(MapSet.member?(ctx.vars, v["name"]), do: "local-variable"), ctx}

      t when t in ["constant_read_node", "constant_path_node"] ->
        name = if t == "constant_read_node", do: resolve_const(v["name"], ctx), else: const_path(v, ctx)

        known =
          name != nil and
            (Map.has_key?(ctx.classes, name) or MapSet.member?(ctx.consts, name) or RuBEAM.Values.core_const?(name))

        # (one that's set in a condition, or in a `begin` that may have failed: whether it was)
        maybe? = known and MapSet.member?(ctx.consts, name) and not Map.has_key?(ctx.classes, name) and not RuBEAM.Values.core_const?(name) and !Process.get({:rubeam_flag, {:lazy_const, name}})
        {if(maybe?, do: quote(do: if(RT.const_set?(unquote(ctx.main), unquote(name)), do: "constant")), else: if(known, do: "constant")), ctx}

      "yield_node" ->
        {quote(do: if(rb_blk != nil, do: "yield")), ctx}

      t when t in ["super_node", "forwarding_super_node"] ->
        info = ctx.classes[ctx.class]
        found = info && ctx.method && find_method(ctx, info.sup, ctx.method)
        {if(found, do: "super"), ctx}

      t when t in ["global_variable_read_node", "instance_variable_write_node", "local_variable_write_node"] ->
        # RuBEAM has no global variables
        {if(t == "global_variable_read_node", do: nil, else: "assignment"), ctx}

      "self_node" -> {"self", ctx}
      "nil_node" -> {"expression", ctx}
      t when t in ["true_node", "false_node"] -> {"expression", ctx}

      "call_node" ->
        name = v["name"]

        case v["receiver"] do
          nil ->
            {quote(do: if(RT.respond_to?(env(), rb_self, unquote(name), true), do: "method")), ctx}

          # `defined?(Rails.env)` without Rails: nil, not a NameError
          %{"type" => rt} = r when rt in ["constant_read_node", "constant_path_node"] ->
            case node("defined_node", %{"value" => r}, ctx) do
              {nil, ctx} ->
                {nil, ctx}

              _ ->
                {rq, ctx} = c(r, ctx)
                {quote(do: if(RuBEAM.Values.truthy(RT.respond_to(env(), unquote(rq), unquote(name))), do: "method")), ctx}
            end

          # `defined?(Rails.application.routes)`: nil when a call before the last
          # one isn't there, or raises
          %{"type" => "call_node"} = r ->
            chain =
              defined_then(r, ctx, fn on, ctx ->
                {rq, _} = c(on, ctx)
                quote(do: if(RuBEAM.Values.truthy(RT.respond_to(env(), unquote(rq), unquote(name))), do: "method"))
              end)

            {quote do
               try do
                 unquote(chain)
               rescue
                 _ -> nil
               end
             end, ctx}

          r ->
            {rq, ctx} = c(r, ctx)
            {quote(do: if(RuBEAM.Values.truthy(RT.respond_to(env(), unquote(rq), unquote(name))), do: "method")), ctx}
        end

      _ ->
        {"expression", ctx}
    end
  end

  # (`yield a, a.pop`: see hoist_args)
  defp node("yield_node", %{"arguments" => %{"arguments" => [_, _ | _] = args}} = n, ctx) when not is_map_key(n, "__hoisted") do
    n = Map.put(n, "__hoisted", true)

    if changes_earlier?(args) do
      {writes, reads} = hoist_args(args)
      c_list(writes ++ [put_in(n, ["arguments", "arguments"], reads)], ctx, false)
    else
      node("yield_node", n, ctx)
    end
  end

  # `yield @config` / `yield x`: the block may hand back its mutated
  # parameters; the variables passed are rebound to them
  defp node("yield_node", %{"arguments" => %{"arguments" => [_ | _] = args}} = n, ctx)
       when not is_map_key(n, "__yb") and ctx.method != nil do
    plain = Enum.all?(args, &(&1["type"] not in ["splat_node", "keyword_hash_node", "block_argument_node", "forwarding_arguments_node"]))
    # (and self, where self can be rebound: `yield(self) if block_given?` in an
    # initialize, ActionDispatch::MiddlewareStack.new { |m| m.use X })
    self_ok? = ctx.kind == :instance and (ctx.init? or ctx.mut?) and not ctx.in_block

    assignable =
      for {%{"type" => t} = a, i} <- Enum.with_index(args),
          t in ["local_variable_read_node", "instance_variable_read_node"] or (t == "self_node" and self_ok?), do: {a, i}

    if plain and assignable != [] do
      l = n["line"]
      id = RuBEAM.Fresh.id()
      res = "__ybr#{id}"

      writes =
        for {a, i} <- assignable do
          pick = %{"type" => "__yb_pick", "id" => id, "i" => i, "cur" => a, "line" => l}
          case a["type"] do
            "self_node" -> %{"type" => "__self_write", "value" => pick, "line" => l}
            "local_variable_read_node" -> %{"type" => "local_variable_write_node", "name" => a["name"], "value" => pick, "line" => l}
            _ -> %{"type" => "__yb_ivar", "name" => a["name"], "value" => pick, "cur" => a, "line" => l}
          end
        end

      stmts =
        [%{"type" => "local_variable_write_node", "name" => res, "line" => l, "value" => %{"type" => "__yb_yield", "id" => id, "yield" => Map.delete(n, "__sync"), "__sync" => n["__sync"], "line" => l}}] ++
          writes ++ [%{"type" => "local_variable_read_node", "name" => res, "line" => l}]

      c(%{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => stmts}}, ctx)
    else
      c(Map.put(n, "__yb", true), ctx)
    end
  end

  defp node("__yb_yield", %{"id" => id, "yield" => y}, ctx) do
    {aq, _kw, ctx} = c_args(y["arguments"], ctx)

    {quote do
       rb_yargs = unquote(aq)
       :erlang.erase(:rubeam_yb)

       rb_yres =
         case rb_blk do
           f when is_function(f, 1) -> f.(rb_yargs)
           b -> RT.yield_block(env(), b, rb_yargs)
         end

       unquote(ybv(id)) =
         case :erlang.erase(:rubeam_yb) do
           {a, vals} when a === rb_yargs -> vals
           _ -> nil
         end

       rb_yres
     end, ctx}
  end

  # an ivar the block handed back: stored only when the block changed it. A
  # method that may not change self (`yield @name, 0` in a reader) passes an
  # ivar to a block that, by name, might change its parameter, and didn't
  defp node("__yb_ivar", %{"name" => iv, "value" => pick, "cur" => cur, "line" => l}, ctx) do
    {pq, ctx} = c(pick, ctx)
    {cq, ctx} = c(cur, ctx)
    t = tmp()
    {wq, ctx} = c(%{"type" => "instance_variable_write_node", "name" => iv, "value" => %{"type" => "__q__", "q" => t}, "line" => l}, ctx)
    # (the write rebinds rb_self, which an `if` wouldn't let out)
    {quote(do: (unquote(t) = unquote(pq); rb_self = if(unquote(t) !== unquote(cq), do: (unquote(wq); rb_self), else: rb_self); unquote(t))), ctx}
  end

  # self as the block left it (see yield_node)
  defp node("__self_write", %{"value" => v}, ctx) do
    {q, ctx} = c(v, ctx)
    {quote(do: rb_self = unquote(q)), ctx}
  end

  defp node("__yb_pick", %{"id" => id, "i" => i, "cur" => cur}, ctx) do
    {q, ctx} = c(cur, ctx)

    # (a block taking fewer parameters than it's given (`yield(v, klass)`
    # to `do |v|`) hands back only those: the others are as they were)
    v = tmp()
    [last | before] = [quote(do: [unquote(v) | _]) | List.duplicate(quote(do: _), i)]
    vals = Enum.reduce(before, last, fn w, rest -> [{:|, [], [w, rest]}] end)

    {quote do
       case unquote(ybv(id)) do
         unquote(vals) -> unquote(v)
         _ -> unquote(q)
       end
     end, ctx}
  end

  defp node("yield_node", n, ctx) do
    {aq, kw, ctx} = c_args(n["arguments"], ctx)
    # (`yield(*args, **options)` without options: nothing more is given)
    args =
      cond do
        kw == nil -> aq
        is_list(kw) -> quote(do: unquote(aq) ++ [unquote(pairs_hash(kw))])
        true -> quote(do: unquote(aq) ++ RT.kw_args(unquote(kw)))
      end

    # (`yield i += 1`: what an argument assigns wouldn't leave the case's branch)
    {pre, args} =
      if MapSet.size(assigned((n["arguments"] || %{})["arguments"] || [])) > 0,
        do: (t = tmp(); {[quote(do: unquote(t) = unquote(args))], t}),
        else: {[], args}

    {quote do
       unquote_splicing(pre)
       case rb_blk do
         f when is_function(f, 1) -> f.(unquote(args))
         b -> RT.yield_block(env(), b, unquote(args))
       end
     end, ctx}
  end

  # (a super is on self: see the hoisting of a call's arguments)
  defp node("super_node", %{"arguments" => %{"arguments" => [_ | _] = args}} = n, ctx) when not is_map_key(n, "__hoisted") do
    n = Map.put(n, "__hoisted", true)

    if hoist_args?(%{"receiver" => nil}, args) do
      {writes, reads} = hoist_args(args)
      c_list(writes ++ [put_in(n, ["arguments", "arguments"], reads)], ctx, false)
    else
      node("super_node", n, ctx)
    end
  end

  defp node("super_node", n, ctx) do
    {aq, kw, ctx} = c_args(n["arguments"], ctx)
    {bq, tag, ctx} = c_block_arg(n["block"], ctx)
    {q, ctx} = c_super(aq, kw || nil, bq || blk_var(), n, ctx)
    {with_break(q, tag), ctx}
  end

  # in a method that changes its arguments (`sql << x; super`), the current
  # values are passed, and what super changed in them comes back (see c_super)
  # (a bare super passes the parameters as they are now: `properties =
  # Hash[properties]; properties[:bufvar] ||= …; super` in Erubi's subclass)
  defp node("forwarding_super_node", n, ctx) do
    inout? = (ctx.mut[ctx.method] || %{inout: []}).inout != [] and not ctx.init?
    own = ctx.kind in [:instance, :class] && own_def(ctx)
    ps = own && own["parameters"]
    # (nor would the arguments as they came have the defaults of those not given)
    defaults? = ps != nil and ((ps["optionals"] || []) != [] or Enum.any?(ps["keywords"] || [], &(&1["type"] == "optional_keyword_parameter_node")))
    ps = if ps && (inout? or (all_named?(ps) and (defaults? or rebinds_params?(own, ps)))), do: ps, else: nil

    case ps && Namespaces.forwarded_args(ps) do
      {args, _} when is_list(args) and args != [] ->
        node("super_node", %{n | "type" => "super_node"} |> Map.put("arguments", %{"type" => "arguments_node", "arguments" => args, "line" => n["line"]}), ctx)

      _ ->
        forwarding_super(n, ctx)
    end
  end

  # `@h[:a] ||= @h.delete(:b)`: `@h[:a] || (@h[:a] = @h.delete(:b))`, whose branch
  # carries what the value changed out
  defp node("index_or_write_node", %{"receiver" => %{"type" => rt} = r, "arguments" => %{"arguments" => ks} = args, "value" => v, "line" => l} = n, ctx)
       when rt in ["local_variable_read_node", "instance_variable_read_node"] and not is_map_key(n, "__value_kept") do
    if Enum.all?(ks, &steady_key?/1) and changes_receiver?(%{"receiver" => r, "name" => "[]="}, [v]) do
      call = %{"type" => "call_node", "receiver" => r, "block" => nil, "line" => l}
      set = Map.merge(call, %{"name" => "[]=", "arguments" => %{args | "arguments" => ks ++ [v]}, "__memo_in" => true})
      paren = %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [set]}}
      c(%{"type" => "or_node", "left" => Map.merge(call, %{"name" => "[]", "arguments" => args}), "right" => paren, "line" => l}, ctx)
    else
      node("index_or_write_node", Map.put(n, "__value_kept", true), ctx)
    end
  end

  defp node("index_operator_write_node", n, ctx), do: c_index_write(n, ctx, n["binary_operator"])
  # (in a class method `@h` is class-level state, which the write must reach:
  # `@local_storage[key] ||= block.call` memoizes across calls and requests)
  # here self can't change: a holder keeps the new entry, anything else raises
  # (the entry would be lost)
  defp node("index_or_write_node", %{"receiver" => %{"type" => "instance_variable_read_node", "name" => iv}} = n, %{init?: false, mut?: false, kind: :instance} = ctx) do
    {r, ctx} = c(n["receiver"], ctx)
    {aq, _, ctx} = c_args(n["arguments"], ctx)
    {rhs, ctx} = c(n["value"], ctx)
    {h, idx, v, h2} = {tmp(), tmp(), tmp(), tmp()}

    store =
      quote do
        {_, unquote(h2), _} = RT.mutating(env(), unquote(h), "[]=", unquote(idx) ++ [unquote(v)], nil, nil)
        RuBEAM.Holder.memo_in(rb_self, unquote(String.to_atom(iv)), unquote(h2))
        unquote(v)
      end

    fail = quote(do: RT.memo_error(unquote(iv), unquote(ctx.method)))

    {quote do
       unquote(h) = unquote(r)
       unquote(idx) = unquote(aq)

       RT.call(env(), unquote(h), :"[]", "[]", unquote(idx), nil, nil) ||
         (
           unquote(v) = unquote(rhs)
           unquote(if RuBEAM.Holder.mode(), do: quote(do: if(RuBEAM.Holder.holder?(rb_self), do: unquote(store), else: unquote(fail))), else: fail)
         )
     end, ctx}
  end

  defp node("index_or_write_node", n, ctx), do: c_index_write(n, ctx, :or)

  defp node("call_operator_write_node", n, ctx), do: hold_receiver(n, ctx, true, &c_call_op_write/2)

  # `app.config.action_controller.assets_dir ||= x` (`&&=`): the reader, then
  # the writer only when the value is (isn't) nil or false. The receiver is
  # evaluated once, as in Ruby.
  defp node(t, n, ctx) when t in ["call_or_write_node", "call_and_write_node"],
    do: hold_receiver(n, ctx, false, &c_call_or_write/2)

  defp node(t, n, _ctx), do: unsupported(n, "#{t}")

  # `when (t = next_token) && …`, `when @s.skip(/x/)`: a condition that changes
  # variables, which the later conditions and the bodies see. As `if`/`elsif`.
  defp case_as_if(%{"conditions" => whens} = n) do
    conds = Enum.flat_map(whens, &(&1["conditions"] || []))

    if MapSet.size(assigned(conds)) > 0 and Enum.all?(conds, &(&1["type"] != "splat_node")) do
      l = n["line"]
      subj = "__case_#{RuBEAM.Fresh.id()}"

      test = fn c ->
        if n["predicate"],
          do: %{"type" => "call_node", "receiver" => c, "name" => "===", "block" => nil, "line" => c["line"],
                "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "local_variable_read_node", "name" => subj, "line" => l}]}},
          else: c
      end

      chain =
        Enum.reduce(Enum.reverse(whens), n["else_clause"], fn w, rest ->
          [c | cs] = Enum.map(w["conditions"], test)
          pred = Enum.reduce(cs, c, &%{"type" => "or_node", "left" => &2, "right" => &1, "line" => w["line"]})
          %{"type" => "if_node", "predicate" => pred, "statements" => w["statements"], "subsequent" => rest, "line" => w["line"]}
        end)

      if n["predicate"] do
        stmts = [%{"type" => "local_variable_write_node", "name" => subj, "value" => n["predicate"], "line" => l}, chain]
        %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "body" => stmts, "line" => l}}
      else
        chain
      end
    end
  end

  defp case_as_if(_), do: nil

  # What a core value of each class answers to respond_to?(name), decided here:
  # the core's method tables and the program's own reopenings of the class
  # (Interpreter.responds?, as the runtime would find them). :ask where the
  # program gives the class its own respond_to? or respond_to_missing?. The
  # runtime uses these unless a method was defined in, or a module included
  # into, a core class at run time (RT.core_changed?).
  @core_shapes ~w(String Array Hash Integer Float Symbol NilClass TrueClass FalseClass)
  defp core_answers(ctx, name) do
    Map.new(@core_shapes, fn k ->
      own = fn m -> match?({_, _}, find_method(ctx, k, m)) end

      answer =
        cond do
          own.("respond_to?") or own.("respond_to_missing?") -> :ask
          name in RuBEAM.Interpreter.every_value() -> true
          true ->
            case find_method(ctx, k, name) do
              {_, _} -> elem(visibility(chain(ctx, k), :methods, :vis, name), 0) == :public
              nil -> RuBEAM.MethodTables.responds?(k, name) == true
            end
        end

      {k, answer}
    end)
  end

  defp safe_call(n, r, ctx) do
    l = n["line"]
    t = "__sn#{RuBEAM.Fresh.id()}"
    rd = %{"type" => "local_variable_read_node", "name" => t, "line" => l}
    stmts = fn b -> %{"type" => "statements_node", "body" => b, "line" => l} end

    test = %{"type" => "call_node", "name" => "!=", "receiver" => rd, "block" => nil, "line" => l,
             "arguments" => %{"type" => "arguments_node", "arguments" => [%{"type" => "nil_node", "line" => l}], "line" => l}}

    c(%{"type" => "parentheses_node", "line" => l, "body" => stmts.([
        %{"type" => "local_variable_write_node", "name" => t, "value" => r, "line" => l},
        %{"type" => "if_node", "line" => l, "predicate" => test, "subsequent" => nil,
          "statements" => stmts.([n |> Map.delete("safe_navigation") |> Map.put("__recv", rd)])}
      ])}, ctx)
  end

  # --- constants -------------------------------------------------------------
  # Ruby's lexical lookup: innermost namespace first, then outwards, then top level.
  # Ruby: lexical scopes first, then the ancestors of the innermost class.
  defp resolve_const(name, ctx) do
    # (core constants too: MULTILINE in a reopened `class Regexp`)
    known = &(Map.has_key?(ctx.classes, &1) or MapSet.member?(ctx.consts, &1) or Map.has_key?(Values.globals(), &1))

    Enum.find_value(ctx.lex, fn cref -> if known.(cref <> "::" <> name), do: cref <> "::" <> name end) ||
      ancestor_const(ctx.lex |> List.first() |> then(&(&1 && ctx.classes[&1])), name, known, ctx) ||
      name
  end

  defp ancestor_const(nil, _name, _known, _ctx), do: nil

  defp ancestor_const(info, name, known, ctx) do
    # included modules first (`include Rack::Utils` brings its constants), then the superclass
    Enum.find_value(info.includes, fn m -> if known.(m <> "::" <> name), do: m <> "::" <> name end) ||
      case info.sup && ctx.classes[info.sup] do
        nil -> nil
        sup -> if known.(sup.name <> "::" <> name), do: sup.name <> "::" <> name, else: ancestor_const(sup, name, known, ctx)
      end
  end

  defp const_path(%{"type" => "constant_read_node", "name" => n}, ctx), do: resolve_const(n, ctx)
  defp const_path(%{"type" => "constant_path_node", "parent" => nil, "name" => n}, _ctx), do: n

  defp const_path(%{"type" => "constant_path_node", "parent" => p, "name" => n}, ctx) do
    case const_path(p, ctx) do
      nil ->
        nil

      # (`SQLite3Adapter::Version` may be the superclass's)
      pn ->
        known = &(Map.has_key?(ctx.classes, &1) or MapSet.member?(ctx.consts, &1))
        full = pn <> "::" <> n
        if known.(full), do: full, else: ancestor_const(ctx.classes[pn], n, known, ctx) || outer_const(p, pn, n, known, ctx) || full
    end
  end

  defp const_path(_, _), do: nil

  # `Net::HTTPBadResponse` in `module Sentry`, run before the file that makes a
  # Sentry::Net loads: the outer Net's then. Every file is loaded here, so when
  # the nearest one hasn't the constant, the next one out that has
  defp outer_const(%{"type" => "constant_read_node", "name" => p}, nearest, n, known, ctx) do
    Enum.find_value(Enum.map(ctx.lex, &(&1 <> "::" <> p)) ++ [p], fn outer ->
      if outer != nearest and known.(outer) and known.(outer <> "::" <> n), do: outer <> "::" <> n
    end)
  end

  defp outer_const(_, _, _, _, _), do: nil

  # A class shares the @@x of the superclass or the module that sets one: the furthest one's, as in
  # Ruby, where a class can't have another by then. (Lower knows only the class it's written in.)
  # What a class's body sets is there when the program has started. What only a method of the
  # superclass sets may never be, so a class whose own body sets one keeps that.
  # One that nothing in the program sets may be set by a method made later (`class_eval` with a text),
  # so whose it is gets asked each time.
  defp cvar_class(o, "@@__thread_default_" <> _, _), do: {:class, o}

  defp cvar_class(o, v, ctx) do
    line = cvar_line(o, ctx.classes, [])
    furthest = fn how -> line |> Enum.filter(&(ctx.cvars[{&1, v}] == how)) |> List.last() end

    case furthest.(:body) || furthest.(:method) do
      nil when tl(line) != [] -> quote(do: RT.cvar_class(unquote(ctx.main), unquote(line), unquote(String.to_atom(v))))
      c -> {:class, c || o}
    end
  end

  defp cvar_line(nil, _, seen), do: Enum.reverse(seen)

  defp cvar_line(c, classes, seen) do
    case classes[c] do
      nil -> Enum.reverse([c | seen])
      _ when length(seen) > 200 -> Enum.reverse(seen)
      k -> cvar_line(k.sup, classes, Enum.reverse(k.includes) ++ [c | seen])
    end
  end

  # (what a change to a reader's value is stored through: made for each reader, it sets nothing of its own)
  defp cvar_sets(%{"type" => "def_node", "name" => "__back_" <> _}, _, acc), do: acc
  defp cvar_sets(%{"type" => "def_node"} = n, _, acc), do: cvar_sets(Map.delete(n, "type"), :method, acc)

  defp cvar_sets(%{"type" => "__cvar_set", "__declared" => true} = n, _, acc), do: cvar_sets(Map.delete(n, "__declared"), :body, acc)

  defp cvar_sets(%{"type" => "__cvar_set", "owner" => o, "name" => v, "value" => x}, where, acc),
    do: cvar_sets(x, where, Map.update(acc, {o, v}, where, &if(&1 == :body, do: :body, else: where)))

  defp cvar_sets(%{} = n, where, acc), do: :maps.fold(fn _, v, acc -> if(is_map(v) or is_list(v), do: cvar_sets(v, where, acc), else: acc) end, acc, n)
  defp cvar_sets(l, where, acc) when is_list(l), do: Enum.reduce(l, acc, &cvar_sets(&1, where, &2))
  defp cvar_sets(_, _, acc), do: acc

  # Constants assigned once to a literal (`VALID = %w(+ - =).freeze`) and never
  # mutated are compiled as that literal: no runtime lookup.
  defp const_lits(stmts) do
    writes = for %{"type" => "constant_write_node", "name" => c, "value" => v} <- stmts, do: {c, v}
    mutated = for %{"type" => "__const_mutate", "const" => c} <- stmts, into: MapSet.new(), do: c
    counts = Enum.frequencies_by(writes, &elem(&1, 0))

    lits =
      for {c, v} <- writes,
          counts[c] == 1 and not MapSet.member?(mutated, c),
          {:ok, lit} <- [literal(v)],
          into: %{},
          do: {c, lit}

    # (`ALL << x` in a method, whichever ALL it means: read and written back as the program runs)
    # (a frozen string stays a literal, and a change to it raises)
    open = for {c, %{"type" => t} = v} when t in ["array_node", "string_node"] <- writes, is_map_key(lits, c), not is_map_key(v, "__frozen"), into: MapSet.new(), do: c |> String.split("::") |> List.last()
    changed = if MapSet.size(open) == 0, do: open, else: changed_consts(stmts, open, MapSet.new())
    if MapSet.size(changed) == 0, do: lits, else: Map.reject(lits, fn {c, _} -> MapSet.member?(changed, c |> String.split("::") |> List.last()) end)
  end

  defp changed_consts(%{"receiver" => %{"type" => t, "name" => c}, "type" => type} = n, open, acc) when t in ["constant_read_node", "constant_path_node"] do
    changed? = MapSet.member?(open, c) and (type != "call_node" or RuBEAM.Mutation.mutator?(n["name"]))
    acc = if changed?, do: MapSet.put(acc, c), else: acc
    changed_consts([n["receiver"]["parent"], n["arguments"], n["block"], n["value"]], open, acc)
  end

  defp changed_consts(%{} = n, open, acc), do: :maps.fold(fn _, v, acc -> if(is_map(v) or is_list(v), do: changed_consts(v, open, acc), else: acc) end, acc, n)
  defp changed_consts(l, open, acc) when is_list(l), do: Enum.reduce(l, acc, &changed_consts(&1, open, &2))
  defp changed_consts(_, _, acc), do: acc

  defp literal(%{"type" => "call_node", "name" => "freeze", "receiver" => r, "arguments" => nil, "block" => nil}), do: literal(r)

  # `IntClass = 1.class`
  defp literal(%{"type" => "call_node", "name" => "class", "receiver" => %{"type" => t}, "arguments" => nil, "block" => nil})
       when t in ["integer_node", "float_node", "string_node", "symbol_node", "array_node"] do
    {:ok, {:class, %{"integer_node" => "Integer", "float_node" => "Float", "string_node" => "String", "symbol_node" => "Symbol", "array_node" => "Array"}[t]}}
  end
  defp literal(%{"type" => t, "value" => v}) when t in ["integer_node", "float_node"], do: {:ok, v}
  defp literal(%{"type" => "string_node", "unescaped" => s}), do: {:ok, s}
  defp literal(%{"type" => "symbol_node", "unescaped" => s}), do: {:ok, {:sym, s}}
  defp literal(%{"type" => "true_node"}), do: {:ok, true}
  defp literal(%{"type" => "false_node"}), do: {:ok, false}
  defp literal(%{"type" => "nil_node"}), do: {:ok, nil}

  defp literal(%{"type" => "array_node", "elements" => els}) do
    Enum.reduce_while(els, {:ok, []}, fn e, {:ok, acc} ->
      case literal(e) do
        {:ok, x} -> {:cont, {:ok, [x | acc]}}
        _ -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, l} -> {:ok, Enum.reverse(l)}
      e -> e
    end
  end

  defp literal(_), do: :error

  # Method#parameters, as `{kind, name}` (and Method#arity from it)
  defp param_list(%{"parameters" => %{"type" => "parameters_node"} = ps}) do
    one = fn kind, %{} = p -> {kind, p["name"]} end

    Enum.map(ps["requireds"] || [], &one.(:req, &1)) ++
      Enum.map(ps["optionals"] || [], &one.(:opt, &1)) ++
      if(ps["rest"] && ps["rest"]["__open"] != false, do: [{:rest, ps["rest"]["name"] |> fwd("*")}], else: []) ++
      Enum.map(ps["__posts"] || Enum.map(ps["posts"] || [], & &1["name"]), &{:req, &1}) ++
      Enum.map(Enum.sort_by(ps["keywords"] || [], &(&1["value"] != nil)), &one.(if(&1["value"], do: :key, else: :keyreq), &1)) ++
      case ps["keyword_rest"] do
        nil -> []
        %{"type" => "forwarding_parameter_node"} -> [{:rest, "*"}, {:keyrest, "**"}, {:block, "&"}]
        %{"name" => "__nokey"} -> [{:nokey, nil}]
        # (RuBEAM.Ruby2Keywords: as Ruby answers for one)
        %{"name" => "__r2k"} -> [{:keyrest, "**"}]
        k -> [{:keyrest, k["name"] |> fwd("**")}]
      end ++
      if(ps["block"], do: [{:block, ps["block"]["name"] |> fwd("&")}], else: [])
  end

  defp param_list(_), do: []

  # (`...` is spelled out as three hidden parameters)
  defp fwd(nil, sign), do: sign
  defp fwd("__fwd_" <> _, sign), do: sign
  defp fwd("__anon_" <> _, sign), do: sign
  defp fwd(name, _), do: name

  defp const_value(full, ctx) do
    cond do
      Map.has_key?(ctx.const_lits, full) -> Macro.escape(ctx.const_lits[full])
      # the process environment, read when used (a Hash snapshot; a change to it
      # goes back with RT.os_env_write)
      full == "ENV" and not MapSet.member?(ctx.consts, full) -> quote(do: RT.os_env())
      # (read when the program runs: a compiled one is kept, and run with other arguments)
      full == "ARGV" and not MapSet.member?(ctx.consts, full) -> quote(do: RT.argv())
      Map.has_key?(Values.globals(), full) and not MapSet.member?(ctx.consts, full) -> Macro.escape(Values.globals()[full])
      Map.has_key?(ctx.classes, full) or Values.builtin?(full) or full in ["Comparable", "Kernel"] -> {:class, full}
      true -> quote(do: RT.const_get(unquote(ctx.main), unquote(full)))
    end
  end

  # `rescue Foo` / `rescue A::B::Error`: user classes resolve lexically to their
  # full name; anything else (builtins) keeps its written name.
  defp rescue_class(%{"type" => t} = node, ctx) when t in ["constant_read_node", "constant_path_node"] do
    case class_receiver(node, ctx) do
      nil when t == "constant_read_node" -> node["name"]
      nil -> const_path(node, ctx) || unsupported(node, "dynamic rescue class")
      full -> full
    end
  end

  defp rescue_class(node, _ctx), do: unsupported(node, "dynamic rescue class")

  # `F` where `F = Google::Apis::FcmV1`, and what's in it: `F::Message`
  defp through_alias?(nil, _), do: false

  defp through_alias?(n, ctx) do
    via = const_path(n, ctx)

    (via != nil and not Map.has_key?(ctx.classes, via) and MapSet.member?(ctx.consts, via)) or
      (n["type"] == "constant_path_node" and not Map.has_key?(ctx.classes, via) and through_alias?(n["parent"], ctx))
  end

  # `Err = Other::Error` then `rescue Err`: a constant holding a class
  defp const_alias?(node, ctx) do
    class_receiver(node, ctx) == nil and
      case (node["type"] == "constant_read_node" && node["name"]) || const_path(node, ctx) do
        name when is_binary(name) ->
          Enum.any?(ctx.consts, &(&1 == name or String.ends_with?(&1, "::" <> name)))

        _ ->
          false
      end
  end

  defp dyn_rescue(%{"type" => t} = node, ctx) when t in ["constant_read_node", "constant_path_node"] do
    if const_alias?(node, ctx), do: elem(c(node, ctx), 0), else: dyn_rescue_name(node, ctx)
  end

  defp dyn_rescue(%{"type" => "splat_node", "expression" => e}, ctx), do: {:splat, elem(c(e, ctx), 0)}
  defp dyn_rescue(node, ctx), do: elem(c(node, ctx), 0)

  defp dyn_rescue_name(%{"type" => t} = node, ctx) do
    case class_receiver(node, ctx) || (t == "constant_read_node" && node["name"]) || const_path(node, ctx) do
      name when is_binary(name) -> name
      _ -> elem(c(node, ctx), 0)
    end
  end

  # Receiver of `X.m` / `A::B.m` if it names a user class or module.
  defp class_receiver(node, ctx) do
    case const_path(node, ctx) do
      nil -> nil
      full -> if Map.has_key?(ctx.classes, full), do: full, else: ctx.const_classes[full]
    end
  end

  # `Headers = ::Rack::Headers`, assigned once: a class by another name, called
  # as directly as by its own (`Headers.new`)
  defp const_classes(stmts) do
    counts = Enum.frequencies(for %{"type" => "constant_write_node", "name" => c} <- stmts, do: c)
    mutated = for %{"type" => "__const_mutate", "const" => c} <- stmts, into: MapSet.new(), do: c

    for {c, target} <- Process.get({__MODULE__, :class_aliases}, %{}), counts[c] == 1, not MapSet.member?(mutated, c), into: %{}, do: {c, target}
  end

  defp tup_vars(names), do: tup(Enum.map(names, &v/1) |> then(&if(length(&1) == 2, do: &1, else: &1)))

  defp c_multi_write(n, ctx) do
    {val, ctx} = c(n["value"], ctx)
    t = tmp()
    names = Enum.map(n["lefts"], &target_name/1)
    rest = n["rest"] && target_name(n["rest"]["expression"])

    {pat_names, call} =
      if rest,
        do: {names ++ [rest], quote(do: RT.mlhs_rest(unquote(t), unquote(length(names)), &env/0))},
        else: {names, quote(do: RT.mlhs(unquote(t), unquote(length(names)), &env/0))}

    # like a single assignment to a captured variable: an error if it runs (it
    # may sit in the closure fallback of a loop that normally threads it)
    case Enum.find(pat_names, &MapSet.member?(ctx.captured, &1)) do
      nil ->
        c_multi_bind(val, t, pat_names, call, ctx)

      nm ->
        {quote(do: RT.captured_error(unquote(nm))), ctx}
    end
  end

  defp c_multi_bind(val, t, pat_names, call, ctx) do
    ctx = %{ctx | vars: MapSet.union(ctx.vars, MapSet.new(pat_names))}
    revec = for nm <- pat_names, MapSet.member?(ctx.vecs, nm), do: quote(do: unquote(v(nm)) = RT.to_vec(unquote(v(nm))))
    # `a, _, _ = …`: a repeated target takes the last value; earlier ones are ignored
    pats =
      pat_names
      |> Enum.with_index()
      |> Enum.map(fn {nm, i} -> if nm in Enum.drop(pat_names, i + 1), do: Macro.var(:_, nil), else: v(nm) end)

    {block([quote(do: unquote(t) = unquote(val)), quote(do: unquote(pats) = unquote(call))] ++ revec ++ [t]), ctx}
  end

  defp target_name(%{"type" => "local_variable_target_node", "name" => n}), do: n
  defp target_name(n), do: unsupported(n, "destructuring into #{n["type"]}")

  defp assign(name, q, ctx) do
    if MapSet.member?(ctx.captured, name) do
      {quote(do: RT.captured_error(unquote(name))), ctx}
    else
      q = if MapSet.member?(ctx.vecs, name), do: quote(do: RT.to_vec(unquote(q))), else: q
      write = quote(do: unquote(v(name)) = unquote(q))
      ctx = %{ctx | vars: MapSet.put(ctx.vars, name)}

      case rbox_stores(ctx, name) do
        [] -> {write, ctx}
        stores -> {block([write | stores] ++ [v(name)]), ctx}
      end
    end
  end

  # an escaping block holds a copy of self: there's no variable to rebind
  # A class's (or module's) instance variables: shared state, like Ruby's
  # the ivar a call changed (`@x[k] ||= v`, compiled as `@x[k] || (@x[k] = v)`: Holder.memo_in)
  defp set_receiver_ivar(%{"__memo_in" => true}, name, q, ctx), do: memo(fn -> set_ivar(name, q, ctx) end, :memo_in)
  defp set_receiver_ivar(_, name, q, ctx), do: set_ivar(name, q, ctx)

  defp set_ivar(name, q, %{kind: kind} = ctx) when kind != :instance,
    do: {quote(do: RT.set_civar(unquote(ctx.main), rb_self, unquote(String.to_atom(name)), unquote(q))), ctx}

  defp set_ivar(name, q, %{in_block: true, self_boxed: false} = ctx),
    do: {ivar_put_or(name, q, quote(do: (_ = unquote(q); RT.block_ivar_error(unquote(name))))), ctx}

  defp set_ivar(name, q, %{self_block: true, kind: :instance} = ctx) do
    t = tmp()
    key = String.to_atom(name)

    {block([
       quote(do: unquote(t) = unquote(q)),
       quote do
         rb_self =
           case rb_self do
             {:class, _} -> (RT.set_civar(unquote(ctx.main), rb_self, unquote(key), unquote(t)); rb_self)
             _ -> unquote(ivar_put(key, t))
           end
       end
     ] ++ rbox_stores(ctx, "__self__") ++ [t]), ctx}
  end

  defp set_ivar(name, q, %{kind: :instance, class: c} = ctx) when c in @of_classes_too or is_map_key(ctx, :extends_class) do
    t = tmp()
    key = String.to_atom(name)

    {block([
       quote(do: unquote(t) = unquote(q)),
       if(ctx.init? or ctx.mut?,
         do: quote(do: rb_self = if(is_struct(rb_self, RuBEAM.Obj), do: unquote(ivar_put(key, t)), else: (RT.set_civar(unquote(ctx.main), rb_self, unquote(key), unquote(t)); rb_self))),
         else: quote(do: if(is_struct(rb_self, RuBEAM.Obj), do: unquote(ivar_put_or(name, t, quote(do: RT.ivar_error(unquote(name))))), else: RT.set_civar(unquote(ctx.main), rb_self, unquote(key), unquote(t)))))
     ] ++ rbox_stores(ctx, "__self__") ++ [t]), ctx}
  end

  defp set_ivar(name, q, ctx) do
    if (ctx.init? or ctx.mut?) and ctx.kind == :instance do
      t = tmp()

      {block([
         quote(do: unquote(t) = unquote(q)),
         quote(do: rb_self = unquote(ivar_put(String.to_atom(name), t)))
       ] ++ rbox_stores(ctx, "__self__") ++ [t]), ctx}
    else
      {ivar_put_or(name, q, quote(do: RT.ivar_error(unquote(name)))), ctx}
    end
  end

  defp c_elem(%{"type" => "splat_node", "expression" => e}, ctx) do
    {q, ctx} = c(e, ctx)
    {{:splat, q}, ctx}
  end

  defp c_elem(%{"type" => "keyword_hash_node"} = kh, ctx), do: c(kh, ctx)
  defp c_elem(e, ctx), do: c(e, ctx)

  # quoted list of {k, v} pairs (possibly with merged splats)
  defp c_pairs(elems, ctx) do
    Enum.reduce(elems, {[], ctx}, fn
      %{"type" => "assoc_node", "key" => k, "value" => val}, {acc, ctx} ->
        {kq, ctx} = c(k, ctx)
        {vq, ctx} = c(val, ctx)
        # (after a `**splat`, which may have the key: `link(**options, class: "x")`)
        {if(is_list(acc), do: acc ++ [{kq, vq}], else: quote(do: RuBEAM.Values.h_put(unquote(acc), unquote(kq), unquote(vq)))), ctx}

      %{"type" => "assoc_splat_node", "value" => val}, {acc, ctx} ->
        {q, ctx} = c(val, ctx)
        {quote(do: RT.hash_merge(env(), unquote(acc), unquote(q))), ctx}
    end)
  end

  # the Hash of these pairs, in the form its size asks for (Values.mh). A table written out is made here
  defp pairs_hash(q) when is_list(q) do
    cond do
      not RuBEAM.Values.large?(q) -> {:hash, q}
      data?(q) -> Macro.escape(RuBEAM.Values.mh({:hash, q}))
      true -> quote(do: RT.kw_hash(unquote(q)))
    end
  end

  defp pairs_hash(q), do: quote(do: RT.kw_hash(unquote(q)))

  defp data?(l) when is_list(l), do: Enum.all?(l, &data?/1)
  defp data?({a, b}), do: data?(a) and data?(b)
  defp data?(x), do: is_atom(x) or is_binary(x) or is_number(x)

  # A hash whose keys are written out and differ (`{ sql: sql, name: name }`) is its
  # pairs as they are: put in one by one, each key was looked for among those before it.
  defp distinct_keys?(pairs) when is_list(pairs) do
    keys = Enum.map(pairs, &elem(&1, 0))
    Enum.all?(keys, &(is_binary(&1) or is_integer(&1) or match?({:sym, s} when is_binary(s), &1))) and keys == Enum.uniq(keys)
  end

  defp distinct_keys?(_), do: false

  # --- if / case ------------------------------------------------------------
  defp c_if(pred, then_n, else_n, ctx, mode) do
    mode = if mode == :discard, do: :discard, else: false
    {pq, ctx} = c_pred(pred, ctx)
    names = threadable(MapSet.union(assigned(then_n), assigned(else_n)), ctx)
    {pre, ctx} = prebind(names, ctx)
    {b1, _} = c_seq(then_n, ctx, mode)
    {b2, _} = c_seq(else_n, ctx, mode)

    q =
      thread(pre, names, fn wrap ->
        quote(do: if(unquote(pq), do: unquote(wrap.(b1)), else: unquote(wrap.(b2))))
      end)

    {q, ctx}
  end

  defp c_case(n, ctx, tail) do
    {sq, ctx} = c(n["predicate"], ctx)
    s = tmp()

    {chain, ctx} =
      List.foldr(n["conditions"], {n["else_clause"], ctx}, fn w, {rest, ctx} ->
        {tests, ctx} = Enum.map_reduce(w["conditions"], ctx, &c_test(&1, s, n["predicate"] != nil, &2))
        test = Enum.reduce(tests, fn t, acc -> quote(do: unquote(acc) or unquote(t)) end)

        node = %{
          "type" => "if_node",
          "line" => w["line"],
          "predicate" => %{"type" => "__q__", "q" => test},
          "statements" => w["statements"],
          "subsequent" => rest
        }

        {node, ctx}
      end)

    {body, ctx} =
      cond do
        tail == :discard -> c_stmt(chain, ctx)
        tail -> c_tail(chain, ctx, tail)
        true -> c(chain, ctx)
      end
    {block([quote(do: unquote(s) = unquote(sq)), body]), ctx}
  end

  # infinities are atoms, but Floats
  defp type_test(f, s) when f in [:is_float, :is_number],
    do: quote(do: unquote({f, [], [s]}) or unquote(s) in [:infinity, :neg_infinity, {:nan}])

  # a Proc is a %RuBEAM.Proc{} (blocks, lambdas), a function, or a symbol/composed proc
  defp type_test(:is_proc, s),
    do: quote(do: is_function(unquote(s)) or is_struct(unquote(s), RuBEAM.Proc) or
                  (is_tuple(unquote(s)) and tuple_size(unquote(s)) in [2, 3] and elem(unquote(s), 0) in [:symproc, :compose]))

  defp type_test(:is_sym, s), do: quote(do: is_tuple(unquote(s)) and tuple_size(unquote(s)) == 2 and elem(unquote(s), 0) == :sym)

  defp type_test(:is_hash, s),
    do: quote(do: is_tuple(unquote(s)) and ((tuple_size(unquote(s)) == 2 and elem(unquote(s), 0) == :hash) or (tuple_size(unquote(s)) == 3 and elem(unquote(s), 0) in [:dhash, :mhash])))

  defp type_test(f, s), do: {f, [], [s]}

  @type_tests %{
    "Integer" => :is_integer,
    "Float" => :is_float,
    "Numeric" => :is_number,
    "String" => :is_binary,
    "Array" => :is_list,
    "NilClass" => :is_nil,
    "Proc" => :is_proc,
    "Symbol" => :is_sym,
    "Hash" => :is_hash
  }

  # `Numeric` is is_number/1 unless a user class (BigDecimal, Duration) extends it
  defp fast_type(k, ctx) do
    if k == "Numeric" and once_a_program(:numeric_subclass, fn -> Enum.any?(ctx.classes, fn {_, c} -> c.sup == "Numeric" end) end), do: nil, else: @type_tests[k]
  end

  defp c_test(pat, _s, false, ctx) do
    {q, ctx} = c(pat, ctx)
    {quote(do: RuBEAM.Values.truthy(unquote(q))), ctx}
  end

  defp c_test(%{"type" => "constant_read_node", "name" => c} = pat, s, true, ctx) do
    # (a module's own Hash, `class Hash < ::Hash` in Hashie, isn't Ruby's)
    case const_path(pat, ctx) in [nil, c] && builtin_test(c, s, ctx) do
      no when no in [nil, false] -> object_test(pat, s, ctx)
      test -> {test, ctx}
    end
  end

  defp c_test(%{"type" => t} = pat, s, true, ctx) when t in ~w(integer_node float_node string_node symbol_node nil_node true_node false_node) do
    {q, ctx} = c(pat, ctx)
    test = quote(do: unquote(s) == unquote(q))
    # (an object that stands for a String, a MIME type, is asked: String#==)
    test = if t == "string_node", do: quote(do: unquote(test) or (is_map(unquote(s)) and RT.case_eq(env(), unquote(q), unquote(s)))), else: test
    {test, ctx}
  end

  defp c_test(%{"type" => "range_node", "left" => %{"type" => "integer_node", "value" => a}, "right" => %{"type" => "integer_node", "value" => b}} = r, s, true, ctx) do
    hi = if r["exclude_end"], do: quote(do: unquote(s) < unquote(b)), else: quote(do: unquote(s) <= unquote(b))
    {quote(do: is_number(unquote(s)) and unquote(s) >= unquote(a) and unquote(hi)), ctx}
  end

  defp c_test(%{"type" => "regular_expression_node"} = pat, s, true, %{quiet: true} = ctx) do
    {q, ctx} = c(pat, ctx)
    {quote(do: if(is_binary(unquote(s)), do: RuBEAM.Regexp.match_p(unquote(q), unquote(s), nil),
                                         else: RuBEAM.Regexp.quietly(fn -> RT.case_eq(env(), unquote(q), unquote(s)) end))), ctx}
  end

  defp c_test(%{"type" => "splat_node", "expression" => e}, s, true, ctx) do
    {q, ctx} = c(e, ctx)
    {quote(do: Enum.any?(RT.splat(env(), unquote(q)), &RT.case_eq(env(), &1, unquote(s)))), ctx}
  end

  defp c_test(pat, s, true, ctx), do: object_test(pat, s, ctx)

  defp object_test(pat, s, ctx) do
    case user_class_test(pat, s, ctx) do
      nil ->
        {q, ctx} = c(pat, ctx)
        {quote(do: RT.case_eq(env(), unquote(q), unquote(s))), ctx}

      test ->
        {test, ctx}
    end
  end

  # is `s` a K (a constant naming a class known while compiling), or nil
  defp class_test(pat, s, ctx) do
    lit = (full = const_path(pat, ctx)) && ctx.const_lits[full]

    case {lit, pat} do
      {{:class, k}, _} -> builtin_test(k, s, ctx)
      {_, %{"type" => "constant_read_node", "name" => k}} when is_map_key(@type_tests, k) and full in [nil, k] ->
        builtin_test(k, s, ctx) || user_class_test(pat, s, ctx)
      _ -> user_class_test(pat, s, ctx)
    end
  end

  # `x.is_a?(K)` / `kind_of?` with K a statically known class: a type test.
  # (ZRuby makes Kernel#is_a? final to do this. Rails has two classes with one
  # of their own, Duration and TimeWithZone: their instances are asked.)
  defp static_is_a(name, pat, s, ctx) do
    test = class_test(pat, s, ctx)

    own = if test, do: ctx |> method_owners(name) |> Map.keys()

    cond do
      test == nil or Map.has_key?(ctx.mut, name) or length(own) > 20 -> nil
      own == [] -> test
      true ->
        {k, _} = c(pat, ctx)
        {opat, guard} = class_in(ctx, own)

        quote do
          case unquote(s) do
            unquote(opat) when unquote(guard) -> RT.call(env(), unquote(s), unquote(name_atom(name)), unquote(name), [unquote(k)], nil, nil)
            _ -> unquote(test)
          end
        end
    end
  end

  # a builtin class, or nil: what its values look like, or else a subclass's
  # instance (`class SafeBuffer < String`)
  defp builtin_test(k, s, ctx) do
    if f = fast_type(k, ctx), do: quote(do: unquote(type_test(f, s)) or RT.other_is_a?(unquote(s), unquote(String.to_atom(k)), unquote(k), env()))
  end

  # `when SomeUserClass`: unless someone defines `self.===`, a match on the class
  # and its known subclasses, or else a class made while running.
  defp user_class_test(%{"type" => t} = pat, s, ctx) when t in ["constant_read_node", "constant_path_node"] do
    with c when is_binary(c) <- class_receiver(pat, ctx),
         # a reopened builtin (`class Hash; def to_json…`): its values aren't Objs
         false <- Values.builtin?(c),
         false <- ctx.classes[c][:module?] == true,
         nil <- find_method(ctx, c, "===", :smethods) do
      subs = subclasses(ctx, c)
      # (other_is_a? knows any class)
      {opat, guard} = class_in(ctx, listed(ctx, subs))
      quote(do: match?(unquote(opat) when unquote(guard), unquote(s)) or RT.other_is_a?(unquote(s), unquote(String.to_atom(c)), unquote(c), env()))
    else
      _ -> nil
    end
  end

  defp user_class_test(_, _, _), do: nil

  # --- loops ---------------------------------------------------------------
  # early: nil, or {mode, rest} when the loop is a statement of a method body
  # (mode :method | :mut) followed by `rest`. Then statement-level guard returns
  # in the loop body (`return x if c`) exit through the loop function's result
  # ({:__rb_ret, value}) instead of a throw, and `rest` runs in the other branch.
  defp c_while(n, ctx, negate, early \\ nil) do
    before = Process.put(:rubeam_rev_blocks, 0)
    done = c_while(n, ctx, negate, early, true)
    # (as in c_iter_body)
    if Process.put(:rubeam_rev_blocks, before) == 0, do: done, else: c_while(n, ctx, negate, early, false)
  end

  defp c_while(n, ctx, negate, early, rev?) do
    names = threadable(MapSet.union(assigned(n["predicate"]), assigned(n["statements"])), ctx)
    {pre, ctx} = prebind(names, ctx)
    tag = RuBEAM.Fresh.tag("loop")
    # Append-only accumulators (`a << x` and nothing else touches `a` in the loop)
    # are built by prepending and reversed once on exit: O(1) per append.
    rev = if rev?, do: rev_names(n, names, ctx), else: []
    pre = pre ++ Enum.map(rev, &rev_q/1)
    lctx = %{ctx | loop: %{tag: tag, names: names}, rev: MapSet.union(ctx.rev, MapSet.new(rev))}

    {pq, _} = c(n["predicate"], lctx)
    vars = Enum.map(names, &v/1)
    tv = tup_vars(names)
    lv = tmp()
    recur = quote(do: unquote(lv).(unquote_splicing([lv | vars])))

    requested = early

    {bq, early} =
      case early do
        {mode, _rest} ->
          # the body ends in the recursive call; bail out (old shape) if it uses `next`
          q = early_body(body_list(n["statements"]), %{lctx | mconv: ctx.mconv}, mode, recur)
          if flag?({:wnext, tag}), do: {elem(c_seq(n["statements"], lctx, :discard), 0), nil}, else: {q, early}

        nil ->
          {elem(c_seq(n["statements"], lctx, :discard), 0), nil}
      end

    pq = if negate, do: quote(do: !unquote(pq)), else: pq

    step =
      if flag?({:wnext, tag}) do
        quote do
          unquote(tv) =
            try do
              unquote(bq)
              unquote(tv)
            catch
              :throw, {:rb_wnext, unquote(tag), vals} -> vals
            end
        end
      else
        bq
      end

    loop_step = if early, do: step, else: block([step, recur])

    loopfn =
      quote do
        unquote(lv) = fn unquote_splicing([lv | vars]) ->
          if unquote(pq) do
            unquote(loop_step)
          else
            unquote(tup([nil | vars]))
          end
        end
      end

    call = quote(do: unquote(lv).(unquote_splicing([lv | vars])))

    call =
      if flag?({:wbreak, tag}) do
        quote do
          try do
            unquote(call)
          catch
            :throw, {:rb_wbreak, unquote(tag), val, unquote(tv)} -> unquote(tup([quote(do: val) | vars]))
          end
        end
      else
        call
      end

    t = tmp()
    post = Enum.map(rev, &rev_q/1)

    case {early, requested} do
      {nil, nil} ->
        {block(pre ++ [loopfn, {:=, [], [tup([t | vars]), call]}] ++ post ++ [t]), ctx}

      {nil, {mode, rest}} ->
        # fell back (the loop uses `next`): the loop is a plain statement before `rest`
        {rest_q, ctx} = c_list(rest, ctx, mode)
        {block(pre ++ [loopfn, {:=, [], [tup([t | vars]), call]}] ++ post ++ [rest_q]), ctx}

      {{mode, rest}, _} ->
        {rest_q, ctx} = c_list(rest, ctx, mode)
        r = tmp()

        q =
          quote do
            case unquote(call) do
              {:__rb_ret, unquote(r)} ->
                unquote(r)

              unquote(tup([t | vars])) ->
                _ = unquote(t)
                unquote(block(post ++ [rest_q]))
            end
          end

        {block(pre ++ [loopfn, q]), ctx}
    end
  end

  # Loop body in continuation style: statements run in order and the body ends
  # in `recur`; a statement-level guard return exits with {:__rb_ret, value}.
  defp early_body([], _ctx, _mode, recur), do: recur

  defp early_body([s | rest], ctx, mode, recur) do
    if guard_return?(s) do
      {pq, ctx} = c(s["predicate"], ctx)
      {init, [ret]} = Enum.split(body_list(s["statements"]), -1)
      {iq, _} = c_list(init, ctx, :discard)
      {rq, _} = c_args_value(ret["arguments"], ctx)
      val = if mode == :mut, do: quote(do: {unquote(rq), rb_self, unquote(ctx.mconv)}), else: rq
      yes = block([iq, quote(do: {:__rb_ret, unquote(val)})])
      no = early_body(rest, ctx, mode, recur)

      if s["type"] == "if_node",
        do: quote(do: if(unquote(pq), do: unquote(yes), else: unquote(no))),
        else: quote(do: if(unquote(pq), do: unquote(no), else: unquote(yes)))
    else
      {q, ctx} = c_stmt(s, ctx)
      block([q, early_body(rest, ctx, mode, recur)])
    end
  end

  # A loop whose body has a statement-level guard return (see c_while/4).
  defp early_loop?(%{"type" => t, "statements" => st}) when t in ["while_node", "until_node"],
    do: Enum.any?(body_list(st), &guard_return?/1)

  defp early_loop?(_), do: false

  # True if every read of `name` in the loop is the receiver of a statement-level
  # `name << x` / `name.push(x)` (whose argument doesn't mention `name`), and
  # nothing else assigns it. Then nobody can observe the reversed order mid-loop.
  # (In a loop inside this one too. One already built in reverse by an outer loop stays so. A `rescue` around the loop
  # sees the array as far as it got.)
  defp rev_names(loop, names, ctx) do
    seen = Enum.flat_map(ctx.rbox, &elem(&1, 1))
    Enum.filter(names, &(MapSet.member?(ctx.vars, &1) and not MapSet.member?(ctx.vecs, &1) and not MapSet.member?(ctx.rev, &1) and &1 not in seen and append_only?(loop, &1, ctx)))
  end

  defp rev_q(name), do: quote(do: unquote(v(name)) = if(is_list(unquote(v(name))), do: :lists.reverse(unquote(v(name))), else: unquote(v(name))))

  defp append_only?(loop, name, ctx) do
    nodes = [loop["predicate"], loop["statements"]]
    appends = stmt_appends(loop["statements"], name, ctx)
    appends > 0 and Enum.sum(Enum.map(nodes, &count_reads(&1, name))) == appends and not Enum.any?(nodes, &writes?(&1, name))
  end

  defp count_reads(%{"type" => "local_variable_read_node", "name" => n}, name) when n == name, do: 1
  defp count_reads(%{} = node, name), do: node |> Types.children() |> Enum.map(&count_reads(&1, name)) |> Enum.sum()
  defp count_reads(_, _), do: 0

  defp writes?(%{"type" => t, "name" => n}, name)
       when n == name and
              t in ~w(local_variable_write_node local_variable_operator_write_node local_variable_or_write_node
                      local_variable_and_write_node local_variable_target_node),
       do: true

  defp writes?(%{} = node, name), do: node |> Types.children() |> Enum.any?(&writes?(&1, name))
  defp writes?(_, _), do: false

  defp stmt_appends(nil, _, _), do: 0
  defp stmt_appends(%{"type" => "statements_node", "body" => b}, name, ctx), do: Enum.sum(Enum.map(b, &stmt_appends(&1, name, ctx)))
  defp stmt_appends(%{"type" => t} = n, name, ctx) when t in ["else_node", "while_node", "until_node"], do: stmt_appends(n["statements"], name, ctx)
  defp stmt_appends(%{"type" => "if_node"} = n, name, ctx), do: stmt_appends(n["statements"], name, ctx) + stmt_appends(n["subsequent"], name, ctx)
  defp stmt_appends(%{"type" => "unless_node"} = n, name, ctx), do: stmt_appends(n["statements"], name, ctx) + stmt_appends(n["else_clause"], name, ctx)

  defp stmt_appends(%{"type" => "case_node"} = n, name, ctx),
    do: Enum.sum(Enum.map(n["conditions"], &stmt_appends(&1["statements"], name, ctx))) + stmt_appends(n["else_clause"], name, ctx)

  defp stmt_appends(%{"type" => "call_node", "block" => %{"type" => "block_node"} = b} = n, name, ctx),
    do: if(iter_loop?(n, ctx), do: stmt_appends(b["body"], name, ctx), else: 0)

  defp stmt_appends(n, name, _), do: if(rev_append?(n, MapSet.new([name])), do: 1, else: 0)

  defp rev_append?(%{"type" => "call_node", "name" => m, "block" => nil, "receiver" => %{"type" => "local_variable_read_node", "name" => r}} = n, rev)
       when m in ["<<", "push"] do
    case n["arguments"] do
      %{"arguments" => [arg]} -> MapSet.member?(rev, r) and count_reads(arg, r) == 0 and arg["type"] not in ["splat_node", "keyword_hash_node"]
      _ -> false
    end
  end

  defp rev_append?(_, _), do: false

  # what `then` makes of the variable that has r's value: each call of the chain is made once, when what's
  # before it has such a method. nil otherwise
  defp defined_then(%{"type" => "call_node", "name" => name, "line" => l} = r, ctx, then) do
    kept = fn r, ctx ->
      t = "__defined#{RuBEAM.Fresh.id(l)}"
      {set, ctx} = c(%{"type" => "local_variable_write_node", "name" => t, "value" => r, "line" => l}, ctx)

      quote do
        unquote(set)
        unquote(then.(%{"type" => "local_variable_read_node", "name" => t, "line" => l}, ctx))
      end
    end

    case r["receiver"] do
      %{"type" => "call_node"} = on ->
        defined_then(on, ctx, fn on, ctx ->
          {oq, ctx} = c(on, ctx)
          quote(do: if(RuBEAM.Values.truthy(RT.respond_to(env(), unquote(oq), unquote(name))), do: unquote(kept.(%{r | "receiver" => on}, ctx))))
        end)

      # (a name alone, a constant's method, a variable's)
      _ ->
        {there, _} = node("defined_node", %{"value" => r}, ctx)
        if there != nil, do: quote(do: if(unquote(there), do: unquote(kept.(r, ctx))))
    end
  end

  defp c_for(n, ctx) do
    idx = target_name(n["index"])
    names = threadable(MapSet.put(assigned(n["statements"]), idx), ctx)
    {pre, ctx} = prebind(names, ctx)
    {coll, ctx} = c(n["collection"], ctx)
    {bq, _} = c_seq(n["statements"], %{ctx | loop: nil}, :discard)
    tv = tup_vars(names)
    x = tmp()
    c = tmp()

    {block(pre ++ [
       quote(do: unquote(c) = unquote(coll)),
       quote do
         unquote(tv) =
           Enum.reduce(RT.to_list(unquote(c)), unquote(tv), fn unquote(x), unquote(tv) ->
             unquote(v(idx)) = unquote(x)
             unquote(bq)
             unquote(tv)
           end)
       end,
       c
     ]), ctx}
  end

  # --- begin / rescue / ensure ------------------------------------------------
  defp c_begin(n, ctx) do
    resc = n["rescue_clause"]
    ens = n["ensure_clause"]

    cond do
      resc == nil and ens == nil -> c_seq(n["statements"], ctx, false)
      ens != nil and ens["statements"] != nil -> c_ensure(n, ens["statements"], ctx)
      true -> c_rescue(n, rescue_chain(resc), ctx)
    end
  end

  # `ensure` sees what the body (and the rescue clauses) assigned, however they
  # ended, and what it assigns itself stays: so it isn't an `after` (whose
  # variables are the ones from before the `try`). The body's outcome is caught,
  # the clause runs as the statements following it, then the outcome goes on.
  defp c_ensure(n, ens, ctx) do
    main = Map.put(n, "ensure_clause", nil)
    written = assigned([main["statements"], main["else_clause"], main["rescue_clause"] && rescue_parts(main["rescue_clause"])])
    names = written |> MapSet.union(assigned(ens)) |> threadable(ctx)
    {pre, ctx} = prebind(names, ctx)
    saved = written |> threadable(ctx)
    slot = if saved != [], do: Macro.var(:"eslot_#{RuBEAM.Fresh.local()}", nil)
    bctx = if slot, do: %{ctx | rbox: [{slot, saved, false} | ctx.rbox]}, else: ctx
    {body, _} = c_begin(main, bctx)

    {t, res, k, r, st} = {tmp(), tmp(), tmp(), tmp(), tmp()}
    vars = rbox_tuple(saved, false)

    at_exit =
      if slot,
        do: quote(do: (case Process.get(unquote(slot)) do nil -> unquote(vars); s -> s end)),
        else: vars

    try_q =
      quote do
        {unquote(res), unquote(vars)} =
          try do
            unquote(t) = unquote(body)
            {{:ok, unquote(t)}, unquote(vars)}
          catch
            unquote(k), unquote(r) -> {{unquote(k), unquote(r), __STACKTRACE__}, unquote(at_exit)}
          end
      end

    # a `return` in the body of a method that changes self or its arguments
    # carries them: they're what the ensure clause sees, and what goes on (what
    # `return change(io)` did to `io` was lost)
    left =
      cond do
        ctx.in_block or MapSet.size(assigned(ens)) == 0 ->
          []

        ctx.init? ->
          [quote(do: rb_self = (case unquote(res) do {:throw, {:rb_ret, unquote(ctx.ret_tag), s__}, _} -> s__; _ -> rb_self end))]

        is_list(ctx.mconv) ->
          back = [quote(do: rb_self) | ctx.mconv]
          # (an argument that went into *rest isn't a variable: it stays)
          into = Enum.map(back, fn {n, _, c} = var when is_atom(n) and is_atom(c) -> var; _ -> quote(do: _) end)
          # (a parameter after an optional one: its place is known as it runs, see RT.post_out)
          posts_back =
            for {{{:., _, [_, :post_out]}, _, [a, kw, kw?, i, nreq, opts, posts]}, k} <- Enum.with_index(ctx.mconv),
                {{n, _, c} = var, mine} when is_atom(n) and is_atom(c) <-
                  Enum.with_index(posts, &{&1, quote(do: at__ == unquote(&2))}) ++ Enum.with_index(opts, &{&1, quote(do: at__ < 0 and unquote(i - nreq == &2))}) do
              quote do
                unquote(var) =
                  case unquote(res) do
                    {:throw, {:rb_ret, unquote(ctx.ret_tag), {_, _, o__}}, _} ->
                      at__ = RT.post_at(unquote(a), unquote(kw), unquote(kw?), unquote(i), unquote(length(posts)))
                      if unquote(mine), do: Enum.at(o__, unquote(k)), else: unquote(var)
                    _ -> unquote(var)
                  end
              end
            end

          posts_back ++ [
            quote do
              unquote(into) =
                case unquote(res) do
                  {:throw, {:rb_ret, unquote(ctx.ret_tag), {_, s__, o__}}, _} -> [s__ | o__]
                  _ -> unquote(back)
                end
            end
          ]

        true ->
          []
      end

    {ens_q, ectx} = c_seq(ens, ctx, :discard)

    go_on =
      quote do
        case unquote(res) do
          {:ok, unquote(t)} -> unquote(t)
          {unquote(k), unquote(r), unquote(st)} -> :erlang.raise(unquote(k), unquote(exit_vars(r, ens, ctx)), unquote(st))
        end
      end

    slot_in = if slot, do: [quote(do: unquote(slot) = make_ref())], else: []
    slot_out = if slot, do: [quote(do: Process.delete(unquote(slot)))], else: []
    {block(pre ++ slot_in ++ [try_q] ++ slot_out ++ left ++ [ens_q, go_on]), %{ectx | rbox: ctx.rbox}}
  end

  defp rescue_parts(r), do: Enum.flat_map(rescue_chain(r), &[&1["reference"], &1["statements"]])

  defp has_var?(q, var), do: elem(Macro.prewalk(q, false, fn x, found -> {x, found or x == var} end), 1)

  # a `return`, `break` or `next` on its way out carries variables (a mutating
  # method's self, a loop's): as the ensure clause left them
  defp exit_vars(r, ens, ctx) do
    if MapSet.size(assigned(ens)) == 0 do
      r
    else
      ret =
        cond do
          ctx.in_block -> []
          ctx.init? -> quote(do: ({:rb_ret, unquote(ctx.ret_tag), _} -> {:rb_ret, unquote(ctx.ret_tag), rb_self}))
          ctx.mconv -> quote(do: ({:rb_ret, unquote(ctx.ret_tag), {v, _, _}} -> {:rb_ret, unquote(ctx.ret_tag), {v, rb_self, unquote(ctx.mconv)}}))
          true -> []
        end

      loop =
        if ctx.loop do
          vars = tup_vars(ctx.loop.names)

          quote do
            {:rb_wnext, unquote(ctx.loop.tag), _} -> {:rb_wnext, unquote(ctx.loop.tag), unquote(vars)}
            {:rb_wbreak, unquote(ctx.loop.tag), v, _} -> {:rb_wbreak, unquote(ctx.loop.tag), v, unquote(vars)}
          end
        else
          []
        end

      case ret ++ loop do
        [] -> r
        clauses -> {:case, [], [r, [do: clauses ++ quote(do: (other -> other))]]}
      end
    end
  end

  defp c_rescue(n, clauses, ctx) do

    names =
        [n["statements"], n["else_clause"] | Enum.flat_map(clauses, &[&1["statements"], &1["reference"]])]
        |> Enum.reduce(MapSet.new(), &MapSet.union(assigned(&1), &2))
        |> threadable(ctx)

      {pre, ctx} = prebind(names, ctx)

      # locals (and, in a mutating method, self) the body writes before raising
      # are what the rescue clause sees, as in Ruby: saved at each write
      body_names = MapSet.intersection(assigned(n["statements"]), MapSet.new(names)) |> MapSet.to_list() |> Enum.sort()
      self? = (ctx.mut? or ctx.init?) and ctx.kind == :instance and MapSet.member?(assigned(n["statements"]), "__self__")
      slot = if clauses != [] and (body_names != [] or self?), do: Macro.var(:"rslot_#{RuBEAM.Fresh.local()}", nil)
      bctx0 = if slot, do: %{ctx | rbox: [{slot, body_names, self?} | ctx.rbox]}, else: ctx

      {body, bctx} = c_seq(n["statements"], bctx0, false)
      bctx = %{bctx | rbox: ctx.rbox}

      body =
        if n["else_clause"] do
          {eq, _} = c_seq(n["else_clause"], bctx, false)
          block([body, eq])
        else
          body
        end

      q =
        thread(pre, names, fn wrap ->
          rescue_part =
            if clauses == [] do
              []
            else
              err = Macro.var(:err, nil)
              exc = Macro.var(:exc, nil)

              conds =
                Enum.map(clauses, fn r ->
                  classes =
                    case r["exceptions"] do
                      [] ->
                        ["StandardError"]

                      list ->
                        if Enum.all?(list, &(&1["type"] in ["constant_read_node", "constant_path_node"] and not const_alias?(&1, ctx))),
                          do: Enum.map(list, &rescue_class(&1, ctx)),
                          # `rescue *exception_classes`, `rescue klass`: resolved when raised
                          else: quote(do: RT.rescue_names(unquote(Enum.map(list, &dyn_rescue(&1, ctx)))))
                    end

                  {ref, rctx} =
                    case r["reference"] do
                      nil -> {[], ctx}
                      tnode -> assign(target_name(tnode), exc, ctx) |> then(fn {q, c} -> {[q], c} end)
                    end

                  # `raise` written in the rescue body: the handled exception is its cause
                  {rb, _} = c_seq(caused_raises(r["statements"], exc), rctx, false)
                  body = wrap.(block(ref ++ [rb]))

                  {:->, [], [[quote(do: RT.exc_match?(env(), unquote(exc), unquote(classes)))], if(calls?(r["statements"]), do: handling(exc, body), else: body)]}
                end)

              fallback = {:->, [], [[true], quote(do: reraise(unquote(err), __STACKTRACE__))]}

              restore =
                if slot do
                  tup = rbox_tuple(body_names, self?)
                  [quote(do: unquote(tup) = case Process.delete(unquote(slot)) do
                       nil -> unquote(tup)
                       saved -> saved
                     end)]
                else
                  []
                end

              [
                rescue: [
                  {:->, [],
                   [
                     [err],
                     block(restore ++ [
                       quote(do: Process.delete(:rubeam_err_line)),
                       quote(do: unquote(exc) = RuBEAM.Interpreter.to_exception(unquote(err))),
                       {:cond, [], [[do: conds ++ [fallback]]]}
                     ])
                   ]}
                ]
              ]
            end

          # a `return` or `break` out of the body: the saved variables go too
          leave =
            if slot,
              do: [catch: quote(do: (:throw, x -> (Process.delete(unquote(slot)); :erlang.raise(:throw, x, __STACKTRACE__))))],
              else: []

          try = {:try, [], [[do: wrap.(if slot, do: block([body_with_cleanup(body, slot)]), else: body)] ++ rescue_part ++ leave]}
          if slot, do: block([quote(do: unquote(slot) = make_ref()), try]), else: try
        end)

      {q, ctx}
  end

  # A rescue clause that calls something: what's raised while it runs, however
  # deep, has the handled exception as its cause. (Paid for once something has
  # been rescued: a method that raises nothing runs none of this.)
  defp handling(exc, body) do
    was = tmp()

    quote do
      unquote(was) = RuBEAM.Builtins.handle(unquote(exc))

      try do
        unquote(body)
      catch
        :error, e -> :erlang.raise(:error, RuBEAM.Builtins.caused(Exception.normalize(:error, e, __STACKTRACE__), unquote(exc)), __STACKTRACE__)
      after
        RuBEAM.Builtins.handled(unquote(was))
      end
    end
  end

  # does a block set anything (a variable of the method around it, perhaps)
  defp binds_outside?(nil), do: false
  defp binds_outside?(%{"type" => t}) when t in ["local_variable_write_node", "multi_write_node", "block_argument_node", "instance_variable_write_node"], do: true
  defp binds_outside?(%{"type" => "local_variable_" <> k}) when k != "read_node", do: true
  defp binds_outside?(%{"type" => "instance_variable_" <> k}) when k != "read_node", do: true
  defp binds_outside?(%{} = n), do: Enum.any?(Map.values(n), &binds_outside?/1)
  defp binds_outside?(l) when is_list(l), do: Enum.any?(l, &binds_outside?/1)
  defp binds_outside?(_), do: false

  defp calls?(%{"type" => t}) when t in ~w(call_node super_node forwarding_super_node yield_node), do: true
  defp calls?(%{"type" => t}) when t in ~w(def_node lambda_node), do: false
  defp calls?(%{} = m), do: Enum.any?(m, fn {_, v} -> calls?(v) end)
  defp calls?(l) when is_list(l), do: Enum.any?(l, &calls?/1)
  defp calls?(_), do: false

  defp body_with_cleanup(body, slot) do
    r = tmp()
    block([quote(do: unquote(r) = unquote(body)), quote(do: Process.delete(unquote(slot))), r])
  end

  defp attr_setter?(ctx, attr) do
    not MapSet.member?(ctx.user_names, attr <> "=") and attr_kind(ctx, attr) == :set
  end

  # Is what r (`cfg.items`) returns put back through its setter?
  # - class-level state through any setter; an object's only through a plain
  #   attr_accessor (a custom `root=` on a shared Nokogiri node does more)
  # - of the class itself when it's known: some other class's `config=` isn't
  #   ActiveRecord::Encryption's, whose mattr_reader :config goes back through write_through
  defp written_back?(%{"name" => attr, "receiver" => rr} = r, ctx) do
    reads?(r) and
      ((rr != nil and rr["type"] in ~w(constant_read_node constant_path_node) and
          (if class_receiver(rr, ctx) != nil, do: static_smethod(rr, attr <> "=", ctx) != nil, else: setter_known?(ctx, attr))) or
         ((rr == nil or rr["type"] in ~w(local_variable_read_node instance_variable_read_node self_node)) and attr_setter?(ctx, attr) and
            own_attr_setter?(ctx, rr, attr)))
  end

  # An element or an attribute is asked for again only where it can be set: `f[1] << 2 << 3` calls the Proc once
  defp kept_places(%{"type" => "call_node", "name" => "__tl_get"}, ctx), do: {[], ctx}

  defp kept_places(%{"type" => "call_node", "name" => name, "receiver" => %{"type" => t} = r} = n, ctx) when t != "self_node" do
    {before, ctx} = kept_places(r, ctx)
    {rq, ctx} = c(r, ctx)
    {arg, ctx} = if name == "[]", do: c(hd(n["arguments"]["arguments"]), ctx), else: {memo_classes(ctx, name), ctx}
    {before ++ [quote(do: RT.keeps?(env(), unquote(rq), unquote(name), unquote(arg)))], ctx}
  end

  defp kept_places(_, ctx), do: {[], ctx}

  # an argument may have taken away what holds the place (`x.h[:b][:c] << 1 << x.h.delete(:b).size`)
  defp gently(%{"type" => "call_node", "receiver" => %{"type" => "call_node"} = r} = n), do: %{n | "receiver" => gently(r)} |> Map.put("safe_navigation", true)
  defp gently(n), do: n

  defp reads?(r), do: r["arguments"] in [nil, %{"arguments" => []}] and r["block"] == nil and Regex.match?(~r/\A[a-z_]\w*\z/, r["name"])

  # ... or can it be asked for once more, being an attribute's? (`cfg.items << a << b`)
  defp read_again?(%{"name" => attr, "receiver" => rr} = r, ctx) do
    reads?(r) and
      (rr == nil or rr["type"] in ~w(self_node constant_read_node constant_path_node) or RuBEAM.Mutation.place?(rr, &read_again?(&1, ctx))) and
      (setter_known?(ctx, attr) or attr_kind(ctx, attr) != nil or
         memo_classes(ctx, attr) != [])
  end

  # the classes with a method that answers with what it keeps: `def self.list = @list ||= []`, `def list = @list`
  defp memo_classes(ctx, name) do
    keeps? = fn
      %{"type" => "def_node", "parameters" => nil, "body" => body} -> memo_body(body) != nil or match?(%{"body" => [%{"type" => "instance_variable_read_node"}]}, body)
      _ -> false
    end

    once_a_program({:memos, name}, fn ->
      Enum.flat_map(ctx.classes, fn {c, k} ->
        if(keeps?.(k.smethods[name]), do: [{:class, c}], else: []) ++ if(keeps?.(k.methods[name]), do: [c], else: [])
      end)
    end)
  end

  # self's writer is its class's (or, in a module, whatever includes it has)
  # a class's: some other class's accessor says nothing of it, and write_through
  # finds its writer, or the variable behind its reader
  # (nor of a method of the program's own top level, which has no accessors)
  defp own_attr_setter?(%{kind: kind}, rr, _attr) when kind in [:class, :main] and (rr == nil or :erlang.map_get("type", rr) == "self_node"), do: false

  defp own_attr_setter?(ctx, rr, attr) do
    if (rr == nil or rr["type"] == "self_node") and ctx.kind == :instance and is_map_key(ctx.classes, ctx.class) do
      case find_method(ctx, ctx.class, attr) do
        {:method, _} -> false
        {:attr, info} -> Enum.any?(info.attrs, &match?({^attr, kind} when kind in [:accessor, :writer], &1))
        _ -> true
      end
    else
      true
    end
  end

  # a setter some class defines (def x= / def self.x= / attr_accessor/attr_writer)
  defp setter_known?(ctx, attr) do
    MapSet.member?(ctx.user_names, attr <> "=") or attr_kind(ctx, attr) == :set or
      once_a_program({:setter, attr}, fn ->
        Enum.any?(ctx.classes, fn {_, k} -> is_map_key(k[:smethods] || %{}, attr <> "=") or is_map_key(k[:methods] || %{}, attr <> "=") end)
      end)
  end

  # what the program's classes have of that name: an attribute with a writer (:set), without one (:read) or none (nil)
  defp attr_kind(ctx, attr) do
    once_a_program({:attr_kind, attr}, fn ->
      Enum.reduce_while(ctx.classes, nil, fn {_, k}, acc ->
        case Enum.filter(k[:attrs] || [], &(elem(&1, 0) == attr)) do
          [] -> {:cont, acc}
          own -> if Enum.any?(own, &(elem(&1, 1) in [:accessor, :writer])), do: {:halt, :set}, else: {:cont, :read}
        end
      end)
    end)
  end

  # saves of the enclosing rescue boxes that hold `name` ("__self__": rb_self)
  defp rbox_stores(ctx, name) do
    for {slot, names, self?} <- ctx.rbox, name in names or (name == "__self__" and self?) do
      quote(do: Process.put(unquote(slot), unquote(rbox_tuple(names, self?))))
    end
  end

  # after a statement: what calls in it changed (`list << x`, `bump`), for the
  # enclosing begin's rescue and ensure. (Assignments are saved as they happen.)
  defp call_stores(_s, %{rbox: []}), do: []

  defp call_stores(s, ctx) do
    written = assigned(s)

    written =
      case s["type"] do
        "local_variable_write_node" -> MapSet.union(MapSet.delete(written, s["name"]), assigned(s["value"]))
        "instance_variable_write_node" -> assigned(s["value"])
        _ -> written
      end

    written |> Enum.flat_map(&rbox_stores(ctx, &1)) |> Enum.uniq()
  end

  defp rbox_tuple(names, self?),
    do: {:{}, [], Enum.map(names, &v/1) ++ if(self?, do: [quote(do: rb_self)], else: [])}

  defp rescue_chain(nil), do: []
  defp rescue_chain(r), do: [r | rescue_chain(r["subsequent"])]

  # --- operators -----------------------------------------------------------
  defp c_binop(op, l, r, ctx) do
    {lq, ctx} = c(l, ctx)
    {rq, ctx} = c(r, ctx)
    lt = ty(l, ctx)
    rt = ty(r, ctx)
    num = [:int, :float]

    q =
      cond do
        lt == :int and rt == :int and Map.has_key?(@int_ops, op) ->
          erl(@int_ops[op], lq, rq)

        lt == :int and rt == :int and op == "/" ->
          quote(do: Integer.floor_div(unquote(lq), unquote(rq)))

        lt == :int and rt == :int and op == "%" ->
          quote(do: Integer.mod(unquote(lq), unquote(rq)))

        lt in num and rt in num and (lt == :float or rt == :float) and op in ["+", "-", "*"] ->
          erl(@int_ops[op], lq, rq)

        lt in num and rt in num and (lt == :float or rt == :float) and op == "/" and not Types.zero_literal?(r) ->
          quote(do: unquote(lq) / unquote(rq))

        lt in num and rt in num and Map.has_key?(@cmp_ops, op) ->
          erl(@cmp_ops[op], lq, rq)

        lt == :str and rt == :str and op == "+" ->
          quote(do: unquote(lq) <> unquote(rq))

        lt == rt and lt in [:str, :bool] and op in ["==", "!="] ->
          erl(@cmp_ops[op], lq, rq)

        # `:sym == x`: Symbol#== is sealed (identity), whatever x is
        op in ["==", "!="] and match?(%{"type" => "symbol_node"}, l) ->
          erl(@cmp_ops[op], lq, rq)

        lt in [:int, :float, :any] and rt in [:int, :float, :any] and
            (Map.has_key?(@int_ops, op) or Map.has_key?(@cmp_ops, op) or op in ["/", "%"]) ->
          a = tmp()
          b = tmp()

          fast =
            case op do
              "/" -> quote(do: Integer.floor_div(unquote(a), unquote(b)))
              "%" -> quote(do: Integer.mod(unquote(a), unquote(b)))
              o -> erl(@int_ops[o] || @cmp_ops[o], a, b)
            end

          slow = user_op(op, a, b, ctx)

          # (`@state != expected`: a Symbol, nil, true or false on the left is
          # equal only to itself, sealed; a String isn't: one equals a SafeBuffer)
          # Two Strings compare bytewise (String#== is sealed, no encoding tags)
          slow =
            if op in ["==", "!="],
              do:
                quote(
                  do:
                    if(unquote(eq_identity(a)) or (is_binary(unquote(a)) and is_binary(unquote(b))),
                      do: unquote(erl(@cmp_ops[op], a, b)),
                      else: unquote(slow)
                    )
                ),
              else: slow

          # (two Strings are a concatenation, sealed: a `s + x` on a local of
          # no type compiles to a test, not to the dispatch of RT.op)
          slow =
            if op == "+",
              do: quote(do: if(is_binary(unquote(a)) and is_binary(unquote(b)), do: unquote(a) <> unquote(b), else: unquote(slow))),
              else: slow

          quote do
            unquote(a) = unquote(lq)
            unquote(b) = unquote(rq)

            if is_integer(unquote(a)) and is_integer(unquote(b)),
              do: unquote(fast),
              else: unquote(slow)
          end

        true ->
          a = tmp()
          b = tmp()
          slow = user_op(op, a, b, ctx)

          # untyped String/Symbol-ish operands: plain Elixir ops (Ruby compares
          # strings bytewise, as Erlang does); everything else dispatches
          body =
            case op do
              o when o in ["==", "!="] ->
                quote do
                  if (is_binary(unquote(a)) and not is_map(unquote(b))) or is_atom(unquote(a)) or is_integer(unquote(a)) or unquote(eq_identity(a)),
                    do: unquote(erl(@cmp_ops[o], a, b)),
                    else: unquote(slow)
                end

              "+" ->
                quote do
                  if is_binary(unquote(a)) and is_binary(unquote(b)), do: unquote(a) <> unquote(b), else: unquote(slow)
                end

              # (String#% is sealed: a format, without the 0.3 us of dispatch)
              "%" ->
                quote do
                  if is_binary(unquote(a)), do: RuBEAM.Builtins.format(unquote(a), RT.fmt_args(unquote(b)), env()), else: unquote(slow)
                end

              o when o in ["<", ">", "<=", ">="] ->
                quote do
                  if is_binary(unquote(a)) and is_binary(unquote(b)), do: unquote(erl(@cmp_ops[o], a, b)), else: unquote(slow)
                end

              _ ->
                slow
            end

          quote do
            unquote(a) = unquote(lq)
            unquote(b) = unquote(rq)
            unquote(body)
          end
      end

    {q, ctx}
  end

  # a left operand equal only to itself: nil, true, false and a Symbol (their
  # == is sealed)
  defp eq_identity(a) do
    quote(do: is_atom(unquote(a)) or (is_tuple(unquote(a)) and tuple_size(unquote(a)) == 2 and :erlang.element(1, unquote(a)) == :sym))
  end

  # Operators some user class defines (Vec#+) dispatch straight to the compiled method.
  defp user_op(op, a, b, ctx) do
    generic = quote(do: RT.op(env(), unquote(op), unquote(a), unquote(b)))

    if MapSet.member?(ctx.user_names, op) do
      apart = hidden(ctx, op)
      # (a private operator: every class listed, so none is taken for a public one)
      ctx = if apart == [], do: ctx, else: %{ctx | own: nil}

      any =
        quote do
          %RuBEAM.Obj{mod: m} when m != nil -> RT.unquote(if(op in @core_names, do: :obj_core_call, else: :obj_call))(unquote(a), unquote(fname(op)), unquote(op), [unquote(b)], nil, nil, env())
        end

      clauses =
        hidden_clauses(ctx, op, [b], nil, nil) ++
        (static_clauses(ctx, op, :all, [a, [b], nil, nil], apart) || any) ++
        if(ctx.own, do: any, else: []) ++ quote(do: (_ -> unquote(generic)))

      {:case, [], [a, [do: clauses]]}
    else
      generic
    end
  end

  defp erl(fun, a, b), do: {{:., [], [:erlang, fun]}, [], [a, b]}

  # --- arguments & blocks ----------------------------------------------------
  defp c_args(nil, ctx), do: {[], nil, ctx}

  defp c_args(%{"arguments" => list}, ctx) do
    {pos, kw, ctx} =
      Enum.reduce(list, {[], nil, ctx}, fn
        %{"type" => "keyword_hash_node", "elements" => els}, {pos, _, ctx} ->
          {q, ctx} = c_pairs(els, ctx)
          # only `**splats`: when they're empty, no keywords are passed at all
          q =
            cond do
              Enum.all?(els, &(&1["type"] == "assoc_splat_node")) -> quote(do: RT.kw_or_nil(unquote(q)))
              # (keys only known when it runs may be the same)
              is_list(q) and length(q) > 1 and not distinct_keys?(q) -> quote(do: RT.kw_uniq(unquote(q)))
              true -> q
            end
          {pos, q, ctx}

        a, {pos, kw, ctx} ->
          {q, ctx} = c_elem(a, ctx)
          {[q | pos], kw, ctx}
      end)

    pos = Enum.reverse(pos)

    args =
      if Enum.any?(pos, &match?({:splat, _}, &1)) do
        chunks = Enum.map(pos, fn {:splat, q} -> quote(do: RT.splat(env(), unquote(q))); q -> [q] end)
        quote(do: Enum.concat(unquote(chunks)))
      else
        pos
      end

    {args, kw, ctx}
  end

  # Returns {block_quoted | nil, break_tag | nil, ctx}
  defp c_block_arg(nil, ctx), do: {nil, nil, ctx}

  defp c_block_arg(%{"type" => "block_node"} = b, ctx) do
    tag = RuBEAM.Fresh.tag("blk")

    # outer variables (and self) the block rebinds: boxed for the call (see with_break)
    names = boxed_names(b, ctx)
    box = if names != [], do: {Macro.var(:"box_#{RuBEAM.Fresh.local()}", nil), names}

    if box, do: Process.put({:rubeam_box, tag}, box)
    if box != nil and b["__self_call"] == true and "__self__" in names, do: Process.put({:rubeam_box_self, tag}, true)
    {q, _} = c_block(b, %{ctx | block_tag: tag, box: box}, false)
    {q, tag, ctx}
  end


  defp c_block_arg(%{"type" => "block_argument_node", "expression" => nil}, ctx), do: {blk_var(), nil, ctx}

  defp c_block_arg(%{"type" => "block_argument_node", "expression" => %{"type" => "symbol_node", "unescaped" => s}} = b, ctx) do
    if b["__each"] == true and s =~ ~r/\A[a-z_]\w*\??\z/ and not Map.has_key?(ctx.mut, s),
      do: {sym_block(s, b["line"], ctx), nil, ctx},
      # (private in some class: called as from here)
      else: {if(is_map_key(ctx.hidden, s) and s =~ ~r/\A[a-z_]\w*\??\z/, do: sym_block(s, b["line"], ctx), else: {:symproc, s}), nil, ctx}
  end

  defp c_block_arg(%{"type" => "block_argument_node", "expression" => e}, ctx) do
    {q, ctx} = c(e, ctx)

    {quote do
       case unquote(q) do
         {:sym, s} -> {:symproc, s}
         other -> other
       end
     end, nil, ctx}
  end

  # `xs.map(&:name)`: `{ |x| x.name }`, a call compiled here, where the Symbol
  # would look the method up for each element. Asked for its parameters, or
  # given more than one argument, it answers as the Symbol does.
  defp sym_block(s, line, ctx) do
    x = "__sym_#{RuBEAM.Fresh.id()}"
    bctx = %{ctx | captured: MapSet.union(ctx.captured, ctx.vars), vars: MapSet.put(ctx.vars, x), types: Map.put(ctx.types, x, :any), loop: nil, in_block: true, init?: false, box: nil}
    recv = %{"type" => "local_variable_read_node", "name" => x, "line" => line}
    {q, _} = c(%{"type" => "call_node", "receiver" => recv, "name" => s, "arguments" => nil, "block" => nil, "line" => line}, bctx)

    quote do
      fn
        :__rubeam_params__ -> %{req: ["x"], opt: [], rest: "args", kw: [], kwrest: nil, block: nil}
        [unquote(v(x))] -> unquote(q)
        args -> RuBEAM.Interpreter.call_block({:symproc, unquote(s)}, args, env())
      end
    end
  end

  defp boxed_names(b, ctx) do
    params = MapSet.new(RuBEAM.Interpreter.params(b["parameters"]) |> then(&(&1.req ++ List.wrap(&1.rest))))
    params = MapSet.union(params, MapSet.new(destructured_names(b["parameters"])))
    written = MapSet.difference(assigned(b["body"]), params)

    locals = written |> MapSet.intersection(ctx.vars) |> MapSet.difference(ctx.captured) |> MapSet.delete("__self__")
    self? = MapSet.member?(written, "__self__") and ctx.kind == :instance and (ctx.mut? or ctx.init?)
    Enum.sort(locals) ++ if(self?, do: ["__self__"], else: [])
  end

  # what the block handed back: read by the writes that follow the yield (__yb_pick),
  # in the same block of statements
  defp ybv(id), do: Macro.var(:"rb_ybv#{id}", nil)

  defp yb_put(names), do: quote(do: Process.put(:rubeam_yb, {unquote(Macro.var(:args, nil)), unquote(Enum.map(names, &v/1))}))

  # leaving a block early: the variables of a boxed one, and parameters it
  # changed, go back to the caller first
  defp store_box(ctx) do
    box =
      case ctx.block_box do
        {ref, names, outer} ->
          vars = tup(Enum.map(names, &if(&1 == "__self__", do: outer, else: v(&1))))
          [quote(do: if(Process.get(unquote(ref)) != nil, do: Process.put(unquote(ref), unquote(vars))))]

        {ref, names} ->
          vars = tup(Enum.map(names, &v/1))
          [quote(do: if(Process.get(unquote(ref)) != nil, do: Process.put(unquote(ref), unquote(vars))))]

        _ ->
          []
      end

    box ++ if(ctx.block_yb, do: [yb_put(ctx.block_yb)], else: [])
  end

  defp with_break(call, nil), do: call

  # A block that rebinds outer variables (`each_pair { |k, v| h[k] = v }` given to
  # a user method that yields): the variables live in a process-dictionary slot
  # for the duration of the call (the block loads them on entry and stores them on
  # exit), and are read back after it. Blocks run in the caller's process, so this
  # is Ruby's semantics; a block that escapes and runs later finds no slot and
  # works on its own copies.
  defp with_break(call, tag, on_break \\ nil) do
    case Process.get({:rubeam_box, tag}) do
      nil ->
        with_break_only(call, tag, on_break)

      {ref, names} ->
        vars = Enum.map(names, &v/1)
        r = tmp()

        {tell, told} =
          if Process.get({:rubeam_box_self, tag}),
            do: {[quote(do: Process.put(:rubeam_sbox, {unquote(ref), rb_self}))], [quote(do: Process.delete(:rubeam_sbox))]},
            else: {[], []}

        # (a call that is itself `rb_self = …`, a `super` into initialize: the
        # self it returns is the one that counts, not the box's, taken before
        # it: InheritableOptions' `super() { |h, k| @parent._get(k) }`)
        self_call =
          case call do
            {:=, _, [{:rb_self, _, _}, rhs]} -> rhs
            {:__block__, _, [{:=, _, [{:rb_self, _, _}, rhs]}, nil]} -> rhs
            _ -> nil
          end

        case {self_call, "__self__" in names} do
          {rhs, true} when rhs != nil ->
            s = tmp()

            block([
              quote(do: unquote(ref) = make_ref()),
              quote(do: Process.put(unquote(ref), unquote(tup(vars))))
            ] ++ tell ++ [
              quote(do: unquote(s) = unquote(with_break_only(rhs, tag, on_break)))
            ] ++ told ++ [
              quote(do: unquote(tup(vars)) = Process.delete(unquote(ref))),
              quote(do: rb_self = unquote(s))
            ])

          _ ->
            block([
              quote(do: unquote(ref) = make_ref()),
              quote(do: Process.put(unquote(ref), unquote(tup(vars))))
            ] ++ tell ++ [
              quote(do: unquote(r) = unquote(with_break_only(call, tag, on_break)))
            ] ++ told ++ [
              quote(do: unquote(tup(vars)) = Process.delete(unquote(ref))),
              r
            ])
        end
    end
  end

  defp with_break_only(call, tag, on_break) do
    if flag?({:break, tag}) do
      val = Macro.var(:val, __MODULE__)
      got = if on_break, do: on_break.(val), else: val

      quote do
        try do
          unquote(call)
        catch
          :throw, {:rubeam_break, unquote(tag), unquote(val), _} -> unquote(got)
        end
      end
    else
      call
    end
  end

  # Blocks & lambdas -> fn args_list -> body end
  # --- instance_eval / instance_exec blocks --------------------------------
  # `Rack::Builder.new do use X; run app end`, `routes.draw do get "/" end`: a
  # block whose bare calls don't resolve where it's written is meant to run with
  # another self. It's compiled twice: as a normal block, and as
  # fn(self, args) -> {value, self}, where those calls go to self (rebinding it
  # when they mutate). instance_eval/instance_exec use the second form.

  # also a block made outside an instance method that uses an object's state
  # (`set_callback :save, :before, -> { @log << :x }` in a class body): it's
  # there to be instance_exec'd on one
  # (a block calling super belongs to its method: never a self-block)
  # (in a self-block, whose context counts as an instance method's, a block using
  # self may be another receiver's too: `Foo.class_eval { define_method(:x) { self } }`)
  # (nor is a call there on self its class's: `on_load(:job) { around_enqueue { |job| puts job } }`,
  # where a class of the program has a `puts` that changes it)
  defp self_block?(body, ctx),
    do: (unresolved_within?(body, ctx) or ((ctx.kind != :instance or ctx.self_block == true) and self_state?(body)) or (ctx.self_block == true and calls_on_self?(body, ctx))) and
          not calls_super?(body)

  defp calls_on_self?(body, ctx) do
    MapSet.member?(assigned(body), "__self__") or
      case self_use(body, ctx, false) do
        %{writes: writes, calls: calls} -> writes or calls != []
        nil -> false
      end
  end

  # a lambda or `proc { … }` made in a class method is kept, and may run on another
  # self that has the class's methods too: has_one_attached's `-> { where(name: name) }`
  # runs on a relation, and `scope`'s `proc { all._exec_scope(…) }` on a subclass.
  # As one in a class body, it's compiled for both
  defp made_to_keep(%{kind: :class} = ctx, true), do: %{ctx | method: nil}
  defp made_to_keep(ctx, _), do: ctx

  # (a nested block's self is ours: `draw { 3.times { |i| resources … } }`)
  # (a template's bare name is a local it's given or a method of the view: nearly every
  # block has one, and was compiled twice for it)
  defp unresolved_within?(%{"__view_local" => _}, _ctx), do: false
  defp unresolved_within?(%{"type" => t}, _ctx) when t in ~w(def_node class_node module_node singleton_class_node lambda_node), do: false
  defp unresolved_within?(%{"type" => "call_node", "receiver" => nil, "name" => name} = n, ctx),
    do: not resolvable?(name, ctx) or n |> Types.children() |> Enum.any?(&unresolved_within?(&1, ctx))

  defp unresolved_within?(%{} = n, ctx), do: n |> Types.children() |> Enum.any?(&unresolved_within?(&1, ctx))
  defp unresolved_within?(list, ctx) when is_list(list), do: Enum.any?(list, &unresolved_within?(&1, ctx))
  defp unresolved_within?(_, _ctx), do: false

  defp calls_super?(%{"type" => t}) when t in ~w(super_node forwarding_super_node), do: true
  defp calls_super?(%{"type" => t}) when t in ~w(def_node class_node module_node singleton_class_node), do: false
  defp calls_super?(%{} = n), do: n |> Types.children() |> Enum.any?(&calls_super?/1)
  defp calls_super?(list) when is_list(list), do: Enum.any?(list, &calls_super?/1)
  defp calls_super?(_), do: false

  defp self_state?(%{"type" => t}) when t in ~w(def_node class_node module_node singleton_class_node), do: false
  defp self_state?(%{"type" => t}) when t in ~w(instance_variable_read_node instance_variable_write_node instance_variable_or_write_node
                                                 instance_variable_operator_write_node instance_variable_and_write_node self_node), do: true
  # (`proc { instance_exec(&scope) }`: on whatever self the proc is run with)
  defp self_state?(%{"type" => "call_node", "receiver" => nil, "name" => n}) when n in ["instance_exec", "instance_eval"], do: true
  defp self_state?(%{} = n), do: n |> Types.children() |> Enum.any?(&self_state?/1)
  defp self_state?(list) when is_list(list), do: Enum.any?(list, &self_state?/1)
  defp self_state?(_), do: false

  # What a block in an instance method does with self, or nil: whether it reads ivars or
  # changes self, and which methods it calls that are its class's own (compiled as calls of
  # those, so no other class's object can stand in). RT.on_self decides by it.
  defp self_use(body, ctx, boxed?) do
    case self_uses(body, ctx, []) do
      [] when not boxed? -> nil
      uses -> %{class: ctx.class, ivars: :ivars in uses, writes: boxed? or :writes in uses, boxed: boxed?, sets: :writes in uses, calls: for({:call, n} <- uses, uniq: true, do: n) |> Enum.sort() |> Enum.take(3)}
    end
  end

  defp self_uses(%{"type" => t}, _ctx, acc) when t in ~w(def_node class_node module_node singleton_class_node), do: acc

  defp self_uses(%{"type" => t} = n, ctx, acc) do
    acc =
      cond do
        t == "instance_variable_read_node" -> [:ivars | acc]
        String.starts_with?(t, "instance_variable_") -> [:ivars, :writes | acc]
        t == "self_node" -> [:self | acc]
        t in ["super_node", "forwarding_super_node"] -> [{:call, "super"} | acc]
        t == "call_node" and (n["receiver"] == nil or n["receiver"]["type"] == "self_node") -> self_call_use(n["name"], ctx) ++ acc
        true -> acc
      end

    n |> Types.children() |> Enum.reduce(acc, &self_uses(&1, ctx, &2))
  end

  defp self_uses(l, ctx, acc) when is_list(l), do: Enum.reduce(l, acc, &self_uses(&1, ctx, &2))
  defp self_uses(_, _ctx, acc), do: acc

  defp self_call_use(name, ctx) do
    cond do
      ctx.class != nil and find_method(ctx, ctx.class, name) != nil -> [{:call, name}]
      name == "instance_variable_get" or name == "instance_variables" -> [:ivars]
      name == "instance_variable_set" -> [:ivars, :writes]
      # (Object's: of the object it's run with)
      name in ~w(send public_send __send__ respond_to? is_a? kind_of? instance_of? class method methods inspect to_s hash nil? object_id
                 dup clone itself frozen? freeze tap then yield_self __rubeam_tap ==) -> [:self]
      name in @kernel_names or Map.has_key?(ctx.top, name) -> []
      true -> [:self]
    end
  end

  defp unresolved_calls(%{"type" => t}, _ctx) when t in ~w(def_node class_node module_node singleton_class_node lambda_node), do: []

  defp unresolved_calls(%{"type" => "call_node", "receiver" => nil, "name" => name} = n, ctx) do
    rest = n |> Map.delete("block") |> Types.children() |> Enum.flat_map(&unresolved_calls(&1, ctx))
    if resolvable?(name, ctx), do: rest, else: [name | rest]
  end

  # nested blocks are self-blocks of their own (or plain closures): not ours
  defp unresolved_calls(%{"type" => "block_node"}, _ctx), do: []
  defp unresolved_calls(%{} = n, ctx), do: n |> Types.children() |> Enum.flat_map(&unresolved_calls(&1, ctx))
  defp unresolved_calls(list, ctx) when is_list(list), do: Enum.flat_map(list, &unresolved_calls(&1, ctx))
  defp unresolved_calls(_, _ctx), do: []

  # a `break` or `return` in a block: they leave what it's called from, which only its
  # plain form knows
  defp leaves?(%{"type" => t}) when t in ~w(break_node return_node), do: true
  defp leaves?(%{"type" => t}) when t in ~w(def_node class_node module_node singleton_class_node), do: false
  defp leaves?(%{} = n), do: n |> Types.children() |> Enum.any?(&leaves?/1)
  defp leaves?(l) when is_list(l), do: Enum.any?(l, &leaves?/1)
  defp leaves?(_), do: false

  # (`include`/`extend`/`prepend` in a block change whatever class the block
  # runs on: `ActiveSupport.on_load(:action_controller) { include X }` is run
  # with ActionController::Base as self)
  defp resolvable?(name, _ctx) when name in ["include", "extend", "prepend"], do: false
  # (what the compiler itself writes, as for a frozen literal)
  defp resolvable?("__rubeam_" <> _, _ctx), do: true

  defp resolvable?(name, ctx) do
    name in @kernel_names or Map.has_key?(ctx.top, name) or
      (ctx.class != nil and ctx.kind == :instance and find_method(ctx, ctx.class, name) != nil) or
      # (a block in a class body, `rescue_from X do |e| render … end`, is kept
      # and run on an instance: the class's own `render` may not be the one meant)
      (ctx.class != nil and ctx.kind == :class and ctx.method != nil and find_method(ctx, ctx.class, name, :smethods) != nil) or
      String.ends_with?(name, "=")
  end

  # -> {what's to run before it, the function}. (box: the variables around the block that it
  # changes, as in c_block2. The self among them is the one around, not this one's)
  defp self_block_fun(b, bind, args, bctx, lambda?, box) do
    {outer, held, got} = {tmp(), tmp(), tmp()}
    vars = if box, do: tup(Enum.map(elem(box, 1), &if(&1 == "__self__", do: held, else: v(&1))))
    names = MapSet.new(unresolved_calls(b["body"], bctx))
    body = b["body"] |> to_self_calls(names) |> mark_shared({nil, nil, false}, bctx)

    sctx = %{bctx | kind: :instance, mut?: true, in_block: false, self_block: true, mconv: nil, loop: nil, class: nil,
                    block_tag: RuBEAM.Fresh.tag("sblk"),
                    block_box: box && Tuple.insert_at(box, 2, held)}

    # a block's `return` ends the method around it, whose self isn't this one
    returns = if not lambda? and (bctx.mconv || bctx.ret_self || bctx.ret_init) && bctx.ret_outer == nil && leaves?(b["body"]), do: tmp()
    sctx = if returns, do: %{sctx | ret_outer: {returns, bctx.mconv}}, else: sctx

    # a lambda's `return` ends the lambda (see c_block2)
    sctx = if lambda?, do: %{sctx | ret_tag: RuBEAM.Fresh.tag("sret"), ret_self: true}, else: sctx

    {sq, _} =
      case body do
        %{"type" => "begin_node"} = bb -> c(bb, sctx)
        # not tail position: self, rebound in a trailing `if`, is returned too
        _ -> c_list(body_list(body), sctx, false)
      end

    r = tmp()

    {pre, load, store} =
      case box do
        nil ->
          {[], [], []}

        {ref, names} ->
          around = tup(Enum.map(names, &if(&1 == "__self__", do: outer, else: v(&1))))

          {if("__self__" in names, do: [quote(do: unquote(outer) = rb_self)], else: []),
           [quote(do: unquote(got) = Process.get(unquote(ref)) || unquote(around)), quote(do: unquote(vars) = unquote(got))],
           [quote(do: if(unquote(got) !== unquote(vars), do: RT.box_put(unquote(ref), unquote(vars), unquote(got), unquote(names))))]}
      end

    # (`next` and `return` bring self with them: it may have changed before)
    leaves =
      if(flag?({:snext, sctx.block_tag}), do: quote(do: (:throw, {:rb_snext, unquote(sctx.block_tag), left} -> left)), else: []) ++
        if(lambda? and flag?(sctx.ret_tag), do: quote(do: (:throw, {:rb_ret, unquote(sctx.ret_tag), left} -> left)), else: [])

    result =
      if leaves == [] do
        block([quote(do: unquote(r) = unquote(sq))] ++ store ++ [quote(do: {unquote(r), rb_self})])
      else
        {:try, [], [[do: block([quote(do: unquote(r) = unquote(sq))] ++ store ++ [quote(do: {unquote(r), rb_self})]), catch: leaves]]}
      end

    {pre ++ if(returns, do: [quote(do: unquote(returns) = rb_self)], else: []),
     quote do
       fn rb_self, unquote(args) ->
         unquote_splicing(bind ++ load)
         unquote(result)
       end
     end}
  end

  # a plain block's body, by its form for a self: with the self there is, which goes back into
  # the slot when it changed (the locals in it are that form's to store)
  defp run_once(fun, args, {ref, names}) do
    {got, was, now, val} = {tmp(), tmp(), tmp(), tmp()}
    around = tup(Enum.map(names, &v/1))

    case Enum.find_index(names, &(&1 == "__self__")) do
      nil ->
        run_once(fun, args, nil)

      i ->
        quote do
          unquote(was) = elem(Process.get(unquote(ref)) || unquote(around), unquote(i))
          {unquote(val), unquote(now)} = unquote(fun).(unquote(was), unquote(args))

          if unquote(now) !== unquote(was) do
            unquote(got) = Process.get(unquote(ref)) || unquote(around)
            RT.box_put(unquote(ref), put_elem(unquote(got), unquote(i), unquote(now)), unquote(got), unquote(names))
          end

          unquote(val)
        end
    end
  end

  defp run_once(fun, args, nil), do: quote(do: elem(unquote(fun).(rb_self, unquote(args)), 0))

  # the unresolved bare calls of a self-block -> calls on self
  defp to_self_calls(%{"type" => t} = n, _names) when t in ~w(def_node class_node module_node singleton_class_node block_node lambda_node), do: n

  defp to_self_calls(%{"type" => "call_node", "receiver" => nil, "name" => name} = n, names) do
    n = Map.new(n, fn {k, v} -> {k, if(k == "block", do: v, else: to_self_calls(v, names))} end)
    if MapSet.member?(names, name), do: %{n | "receiver" => %{"type" => "self_node", "line" => n["line"]}}, else: n
  end

  defp to_self_calls(%{} = n, names), do: Map.new(n, fn {k, v} -> {k, to_self_calls(v, names)} end)
  defp to_self_calls(list, names) when is_list(list), do: Enum.map(list, &to_self_calls(&1, names))
  defp to_self_calls(other, _names), do: other

  defp destructured_names(%{"parameters" => %{"__destructure" => writes}}), do: target_names(writes)
  defp destructured_names(_), do: []

  defp target_names(%{"type" => t, "name" => n}) when t in ["local_variable_target_node", "required_parameter_node"], do: [n]
  defp target_names(%{"type" => "multi_write_node"} = w), do: target_names(w["lefts"]) ++ target_names(w["rest"] && w["rest"]["expression"])
  defp target_names(%{"type" => "multi_target_node"} = w), do: target_names(w["lefts"]) ++ target_names(w["rest"] && w["rest"]["expression"])
  defp target_names(list) when is_list(list), do: Enum.flat_map(list, &target_names/1)
  defp target_names(_), do: []

  defp c_block(b, ctx, lambda?) do
    ps = RuBEAM.Interpreter.params(b["parameters"])

    if ps.opt != [] or ps.last != [] or (ps.kw != [] or ps.kwrest != nil) or ps.block != nil,
      do: c_block(rest_block(b, ps, lambda?), ctx, lambda?),
      else: c_block2(b, ps, ctx, lambda?)
  end

  # `|a, b = 1, *r, k: 2, **kw, &blk|` -> `|*__bargs|` and a prologue: keywords
  # come from a trailing Hash (as with_kw passes them), defaults fill the rest
  defp rest_block(b, ps, lambda?) do
    l = b["line"]
    nreq = length(ps.req)
    kw? = ps.kw != [] or ps.kwrest != nil
    named = Enum.map(ps.kw, fn {k, _} -> ":#{k}" end)
    # a lone array is taken apart for several parameters (not by a lambda, and
    # not for `|a = 1, *rest|`, as in CRuby)
    nopt = length(ps.opt)
    least = nreq + length(ps.last)
    npos = least + nopt
    # `|a, b = 1, c|`: c comes before b, and after what b and a `*rest` took
    taken = "(__bargs.size > #{least} ? #{if(ps.rest, do: "__bargs.size - #{least}", else: "[__bargs.size - #{least}, #{nopt}].min")} : 0)"
    rest = if ps.last == [], do: "__bargs[#{nreq + nopt}..] || []", else: "__bargs.size > #{npos} ? __bargs[#{nreq + nopt}...#{-length(ps.last)}] : []"
    apart? = not lambda? and (npos > 1 or (nreq == 1 and ps.rest != nil))

    # (A call's keywords are a Hash by now. `|h, k: 1|` called with one and no more has an h, unless its keys are those of
    # its keywords; `|h, **o|` has an o, but a lambda, which needs its h, has that)
    names? = "!__bargs.last.empty? && __bargs.last.all? { |__bk, _| [#{Enum.join(named, ", ")}].include?(__bk) }"
    mine = if least > 0 and (ps.kwrest == nil or lambda?), do: " && (__bargs.size > #{least} || (#{names?}))", else: ""
    expected = cond do ps.rest != nil -> "#{least}+"; nopt == 0 -> "#{least}"; true -> "#{least}..#{npos}" end
    wrong = if(least > 0, do: ["__bargs.size < #{least}"], else: []) ++ if(ps.rest == nil, do: ["__bargs.size > #{npos}"], else: [])
    checks = if lambda? and wrong != [], do: [~s|raise ArgumentError, "wrong number of arguments (given \#{__bargs.size}, expected #{expected})" if #{Enum.join(wrong, " \|\| ")}|], else: []

    lines =
      (if kw?, do: ["__bkw = __bargs.last.is_a?(Hash)#{mine} ? __bargs.pop : {}"], else: []) ++
        checks ++
        (if apart?, do: ["__bargs = __bargs[0] if __bargs.size == 1 && __bargs[0].is_a?(Array)"], else: []) ++
        Enum.with_index(ps.req, fn n, i -> "#{n} = __bargs[#{i}]" end) ++
        Enum.with_index(ps.opt, fn {n, _}, i -> "#{n} = __bargs.size > #{least + i} ? __bargs[#{nreq + i}] : BDEF__#{i}" end) ++
        (if ps.rest && ps.rest != "*", do: ["#{ps.rest} = #{rest}"], else: []) ++
        Enum.with_index(ps.last, fn n, i -> "#{n} = __bargs[#{taken} + #{nreq + i}]" end) ++
        Enum.with_index(ps.kw, fn
          {k, :required}, _ -> "#{k} = __bkw.fetch(:#{k})"
          {k, _}, i -> "#{k} = __bkw.key?(:#{k}) ? __bkw[:#{k}] : BKW__#{i}"
        end) ++
        (if ps.kwrest && ps.kwrest != "**", do: ["#{ps.kwrest} = __bkw.except(#{Enum.join(named, ", ")})"], else: []) ++
        (if ps.block && ps.block != "&", do: ["#{ps.block} = __bblk"], else: [])

    prologue =
      lines
      |> Enum.join("\n")
      |> RuBEAM.Parser.parse_string!("(block)")
      |> get_in(["statements", "body"])
      |> relined(l)
      |> as_locals(["__bargs", "__bkw", "__bblk" | ps.req ++ ps.last ++ Enum.map(ps.opt, &elem(&1, 0))])

    defaults = Enum.with_index(ps.opt, fn {_, v}, i -> {"BDEF__#{i}", v} end) ++ Enum.with_index(ps.kw, fn {_, v}, i -> {"BKW__#{i}", v} end)
    prologue = Enum.reduce(defaults, prologue, fn {c, v}, acc -> replace_const_node(acc, c, v) end)

    params = %{"type" => "block_parameters_node", "line" => l,
               "parameters" => %{"type" => "parameters_node", "line" => l, "requireds" => [], "optionals" => [], "posts" => [],
                                 "rest" => %{"type" => "rest_parameter_node", "name" => "__bargs", "line" => l},
                                 "keywords" => [], "keyword_rest" => nil, "block" => nil}}

    # (an empty one gives nil, not what a parameter was set to)
    own = case body_list(b["body"]) do [] -> [%{"type" => "nil_node", "line" => l}]; own -> own end
    body = %{"type" => "statements_node", "line" => l, "body" => prologue ++ own}
    # (what Proc#arity and #parameters answer)
    last = case b["__params"] do {%{last: [_ | _] = l}} -> l; _ -> ps.last end
    told = %{ps | last: last, opt: Enum.map(ps.opt, fn {n, _} -> {n, nil} end), kw: Enum.map(ps.kw, fn {k, v} -> {k, if(v == :required, do: v)} end)}
    Map.merge(b, %{"parameters" => params, "body" => body, "__params" => {told}})
  end

  # names parsed without their declaration: `__bargs` is the block's parameter
  defp as_locals(%{"type" => "call_node", "receiver" => nil, "arguments" => nil, "block" => nil, "name" => n} = c, names) do
    if n in names, do: %{"type" => "local_variable_read_node", "name" => n, "line" => c["line"]}, else: c
  end

  defp as_locals(%{} = m, names), do: Map.new(m, fn {k, v} -> {k, as_locals(v, names)} end)
  defp as_locals(l, names) when is_list(l), do: Enum.map(l, &as_locals(&1, names))
  defp as_locals(x, _), do: x

  defp relined(%{"line" => _} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, relined(v, l)} end)
  defp relined(%{} = n, l), do: Map.new(n, fn {k, v} -> {k, relined(v, l)} end)
  defp relined(list, l) when is_list(list), do: Enum.map(list, &relined(&1, l))
  defp relined(x, _), do: x

  defp replace_const_node(%{"type" => "constant_read_node", "name" => n}, n, v), do: v
  defp replace_const_node(%{} = m, n, v), do: Map.new(m, fn {k, x} -> {k, replace_const_node(x, n, v)} end)
  defp replace_const_node(l, n, v) when is_list(l), do: Enum.map(l, &replace_const_node(&1, n, v))
  defp replace_const_node(x, _, _), do: x

  defp told_names(nil), do: []
  defp told_names({ps}), do: ps.req ++ ps.last ++ Enum.map(ps.opt ++ ps.kw, &elem(&1, 0)) ++ Enum.filter([ps.rest, ps.kwrest, ps.block], &is_binary/1)

  defp c_block2(b, ps, ctx, lambda?) do

    names = ps.req ++ List.wrap(ps.rest)
    # |(a, _), b|: the destructured names are parameters too (they shadow outer ones)
    # (and those that rest_block assigns: `|a = 1, k: 2, &blk|`)
    own = names ++ destructured_names(b["parameters"]) ++ told_names(b["__params"]) ++ (b["own"] || [])
    tag = ctx.block_tag || RuBEAM.Fresh.tag("blk")
    stmts = body_list(b["body"])
    btypes = Types.infer(stmts, Map.merge(Map.take(ctx.types, MapSet.to_list(ctx.vars)), Map.new(names, &{&1, :any})), ctx.rets)

    {box, ctx} = {ctx.box, %{ctx | box: nil}}
    boxed = if box, do: elem(box, 1), else: []
    if ctx.rev != %MapSet{} and not MapSet.disjoint?(ctx.rev, assigned(b["body"])), do: Process.put(:rubeam_rev_blocks, 1)

    bctx = %{
      ctx
      | captured: MapSet.difference(MapSet.union(ctx.captured, ctx.vars), MapSet.new(own ++ boxed)),
        vecs: MapSet.difference(ctx.vecs, MapSet.new(names)),
        vars: MapSet.union(ctx.vars, MapSet.new(["__bblk" | names])),
        types: btypes,
        loop: nil,
        block_tag: tag,
        in_block: true,
        init?: false,
        # a boxed self (see with_break): the block may mutate it
        self_boxed: "__self__" in boxed,
        block_box: box,
        rbox: [],
        mut?: ctx.mut? or "__self__" in boxed
    }

    # `return` in a lambda ends the lambda, not the method it's written in
    bctx = if lambda?, do: %{bctx | ret_tag: RuBEAM.Fresh.tag("lret"), ret_self: false, ret_init: false, mconv: nil, ret_outer: nil}, else: bctx

    # variables handed back after the body (the box, mutated parameters) must see
    # writes in a trailing `if`'s branches, which tail position drops
    yb? = ps.rest == nil and ps.req != [] and mutates_params?(stmts, ps.req, ctx)
    bctx = %{bctx | block_yb: if(yb?, do: ps.req)}

    args = Macro.var(:args, nil)
    kept = lambda? or b["__proc"] == true
    self_block? = self_block?(b["body"], made_to_keep(ctx, kept)) or (b["__with_self"] == true and ctx.kind == :instance and not calls_super?(b["body"]) and self_use(b["body"], ctx, false) != nil)

    # In a block that runs with another self, this one's plain form calls its form for a self
    # with the self there is. Compiled twice at each level, the routes of an application,
    # seven blocks deep, were a function too large for the compiler (128 copies)
    once = if ctx.self_block == true and self_block? and not yb? and not leaves?(b["body"]), do: tmp()

    {body, _} =
      cond do
        once != nil ->
          {run_once(once, args, box), nil}

        match?(%{"type" => "begin_node"}, b["body"]) ->
          c(b["body"], bctx)

        true ->
          c_list(stmts, bctx, if(box != nil or yb?, do: false, else: :block))
      end

    body =
      case if(once, do: nil, else: box) do
        nil ->
          body

        {ref, names} ->
          vars = tup(Enum.map(names, &v/1))
          {r, got} = {tmp(), tmp()}

          # (written back only when a variable changed: most runs of a block
          # change none, where the call that might, `xs.any?`, didn't)
          block([
            quote(do: unquote(got) = Process.get(unquote(ref))),
            quote(do: unquote(got) = unquote(got) || unquote(vars)),
            quote(do: unquote(vars) = unquote(got)),
            quote(do: unquote(r) = unquote(body)),
            quote(do: if(unquote(got) !== unquote(vars), do: RT.box_put(unquote(ref), unquote(vars), unquote(got), unquote(names)))),
            r
          ])
      end

    # a block that mutates its parameters (`configure { |c| c.x = 1 }`) hands
    # their final values back to a `yield` that passed variables (see yield_node)
    body =
      if yb? do
        r = tmp()

        block([
          quote(do: unquote(r) = unquote(body)),
          yb_put(ps.req),
          r
        ])
      else
        body
      end

    body =
      if flag?({:next, tag}) do
        quote do
          try do
            unquote(body)
          catch
            :throw, {:rubeam_next, val, _} -> val
          end
        end
      else
        body
      end

    body =
      if lambda? and flag?(bctx.ret_tag) do
        quote do
          try do
            unquote(body)
          catch
            :throw, {:rb_ret, unquote(bctx.ret_tag), val} -> val
          end
        end
      else
        body
      end

    bind =
      cond do
        ps.rest != nil ->
          nreq = length(ps.req)
          # (a lambda doesn't take an array apart)
          bind = if lambda?, do: :mlhs_rest, else: :block_rest
          [quote(do: unquote(Enum.map(ps.req, &v/1) ++ [v(ps.rest)]) = RT.unquote(bind)(unquote_splicing([args, nreq] ++ if(lambda?, do: [], else: [quote(do: &env/0)]))))]

        names == [] ->
          [quote(do: _ = unquote(args))]

        lambda? ->
          [quote(do: unquote(Enum.map(names, &v/1)) = RT.lambda_args(unquote(args), unquote(length(names))))]

        length(names) == 1 ->
          [quote do
             unquote(v(hd(names))) =
               case unquote(args) do
                 [x] -> x
                 other -> RT.arg1(other)
               end
           end]

        true ->
          [quote(do: unquote(Enum.map(names, &v/1)) = RT.block_args(unquote(args), unquote(length(names)), &env/0))]
      end

    # `|a, &blk|`: the block given to the call comes with its arguments (RT.block_arg)
    bind =
      case b["__params"] do
        {%{block: n}} when is_binary(n) and n != "&" -> [quote(do: {unquote(v("__bblk")), unquote(args)} = RT.block_arg(unquote(args))) | bind]
        _ -> bind
      end

    params = elem(b["__params"] || {%{req: ps.req, opt: [], rest: ps.rest, kw: [], kwrest: nil, block: nil}}, 0)
    # (what a block that isn't compiled for another self does with its own: RT.on_self)
    use = if not self_block? and ctx.kind == :instance, do: self_use(b["body"], ctx, "__self__" in boxed)
    params = Macro.escape(if(use, do: Map.put(params, :self, use), else: params))
    # (a block is a bare function; asked with this atom, never an argument list,
    # it answers its parameters, for Proc#arity and #parameters: Rails picks a
    # notification subscriber's kind by them)
    body = block(if(once, do: [], else: bind) ++ [body])

    f =
      if use do
        quote do
          fn
            :__rubeam_params__ -> unquote(params)
            :__rubeam_self__ -> rb_self
            unquote(args) ->
              rb_self = case(unquote(args), do: ({:rubeam_self, s, _} -> s; _ -> rb_self))
              unquote(args) = case(unquote(args), do: ({:rubeam_self, _, a} -> a; a -> a))
              unquote(body)
          end
        end
      else
        quote(do: fn :__rubeam_params__ -> unquote(params); unquote(args) -> unquote(body) end)
      end

    cond do
      # instance_eval / instance_exec target: also compiled with self as a parameter
      self_block? ->
        {pre, sf} = self_block_fun(b, bind, args, made_to_keep(bctx, kept), lambda?, box)
        made = quote(do: %RuBEAM.Proc{lambda: unquote(lambda?), params: unquote(params), body: {:self_compiled, unquote(f), unquote(once || sf)}})
        {block(pre ++ if(once, do: [quote(do: unquote(once) = unquote(sf)), made], else: [made])), ctx}

      lambda? ->
        {quote(do: %RuBEAM.Proc{lambda: true, params: unquote(params), body: {:compiled, unquote(f)}}), ctx}

      true ->
        {f, ctx}
    end
  end

  # --- sends ---------------------------------------------------------------
  defp c_call_op_write(n, ctx) do
    {r, ctx} = c(n["receiver"], ctx)
    {rhs, ctx} = c(n["value"], ctx)
    cur = tmp()
    val = tmp()

    {upd, ctx} =
      rebind_receiver(n["receiver"], n["write_name"], quote(do: RT.mutating(env(), unquote(r), unquote(n["write_name"]), [unquote(val)], nil, nil)), n, ctx)

    {block([
       quote(do: unquote(cur) = RT.call(env(), unquote(r), unquote(name_atom(n["read_name"])), unquote(n["read_name"]), [], nil, nil)),
       quote(do: unquote(val) = RT.op(env(), unquote(n["binary_operator"]), unquote(cur), unquote(rhs))),
       upd,
       val
     ]), ctx}
  end

  defp c_call_or_write(%{"type" => t} = n, ctx) do
    {r, ctx} = c(n["receiver"], ctx)
    {rhs, ctx} = c(n["value"], ctx)
    rv = tmp()
    cur = tmp()
    ret = tmp()

    # the branch gives {value, receiver, kind}, bound outside it: the
    # receiver's write-back can't rebind a variable inside a case
    write =
      quote do
        val = unquote(rhs)
        {_, new, kind} = RT.mutating(env(), unquote(rv), unquote(n["write_name"]), [val], nil, nil)
        {val, new, kind}
      end

    keep = quote(do: {unquote(cur), unquote(rv), :same})
    mut = if t == "call_or_write_node",
      do: quote(do: if(unquote(cur), do: unquote(keep), else: unquote(write))),
      else: quote(do: if(unquote(cur), do: unquote(write), else: unquote(keep)))

    {upd, ctx} = rebind_receiver(n["receiver"], n["write_name"], mut, n, ctx, ret)

    {block([
       quote(do: unquote(rv) = unquote(r)),
       quote(do: unquote(cur) = RT.call(env(), unquote(rv), unquote(name_atom(n["read_name"])), unquote(n["read_name"]), [], nil, nil)),
       upd,
       ret
     ]), ctx}
  end

  # Call of a mutating method (Swift-style): the callee returns
  # {value, new_receiver, [inout args]}; rebind the receiver and argument variables.
  defp c_mut_call(n, ctx) do
    if n["__recv"] == nil and (ctx.mut[n["name"]].self or String.ends_with?(n["name"], "=")),
      do: hold_receiver(n, ctx, false, &c_mut_call_held/2),
      else: c_mut_call_held(n, ctx)
  end

  # `User.first.post.touch`: the changed post goes back through `User.first`,
  # which must not run again (it's a query; `queue.shift.name.size` would shift
  # twice). What the chain starts with is evaluated once, into temporaries that
  # the write-back uses too. `own?`: the receiver itself as well, for the forms
  # that use it twice (`x.first.n += 1`)
  defp hold_receiver(n, ctx, own?, fun) do
    r = n["receiver"]

    {pre, r2, ctx} =
      cond do
        not match?(%{"type" => "call_node"}, r) or changes_root?(n, r) -> {[], r, ctx}
        own? -> hold(r, ctx)
        true -> hold_inner(r, ctx)
      end

    {q, ctx} = fun.(if(pre == [], do: n, else: Map.put(n, "receiver", r2)), ctx)
    {if(pre == [], do: q, else: block(pre ++ [q])), ctx}
  end

  defp hold(%{"type" => "call_node"} = r, ctx) do
    {pre, r, ctx} = hold_inner(r, ctx)
    {q, ctx} = c(r, ctx)
    t = tmp()
    {pre ++ [quote(do: unquote(t) = unquote(q))], Map.put(r, "__held", t), ctx}
  end

  defp hold_inner(%{"receiver" => %{"type" => "call_node"} = inner} = r, ctx) do
    if (through_reader?(r) or index_through_reader?(r)) and not RuBEAM.Mutation.fresh_value?(r) do
      {pre, inner, ctx} = hold(inner, ctx)
      {pre, Map.put(r, "receiver", inner), ctx}
    else
      {[], r, ctx}
    end
  end

  defp hold_inner(r, ctx), do: {[], r, ctx}

  # `u.post.tags.each { u.post.name << "x" }`: the block or an argument changes
  # what the chain starts from, so it's read again for the write-back
  defp changes_root?(n, r) do
    rest = [n["arguments"], n["block"], n["value"]]

    case chain_root(r) do
      %{"type" => "local_variable_read_node", "name" => l} -> Enum.any?(rest, &(&1 != nil and MapSet.member?(assigned(&1), l)))
      %{"type" => "instance_variable_read_node", "name" => iv} -> mentions_name?(rest, iv)
      _ -> false
    end
  end

  defp chain_root(%{"type" => "call_node", "receiver" => r}), do: chain_root(r)
  defp chain_root(r), do: r

  defp mentions_name?(%{"name" => iv}, iv), do: true
  defp mentions_name?(%{} = n, iv), do: Enum.any?(n, fn {_, x} -> (is_map(x) or is_list(x)) and mentions_name?(x, iv) end)
  defp mentions_name?(l, iv) when is_list(l), do: Enum.any?(l, &mentions_name?(&1, iv))
  defp mentions_name?(_, _), do: false

  # a name that only the text being eval'd now has as mutating (RuBEAM.Eval): the program's
  # classes don't know it, and answer a call of it with the value alone
  defp late?(%{late: names}, name), do: MapSet.member?(names, name)
  defp late?(_, _), do: false

  defp c_mut_call_held(n, ctx) do
    name = n["name"]
    m = ctx.mut[name]
    {aq, kw, ctx} = c_args(if(n["receiver"] == nil, do: pass_vecs(n, ctx), else: n["arguments"]), ctx)
    {bq, tag, ctx} = c_block_arg(n["block"], ctx)
    bq = bq || nil
    kw = kw || nil
    {args_pre, aq, kw, bq} = if n["__recv"] == nil, do: args_first(n, m, aq, kw, bq, ctx), else: {[], aq, kw, bq}
    {args_pre, aq, held_args} = hold_ivar_args(n, m, args_pre, aq, ctx)
    recv = n["receiver"]
    {rq, ctx} = if recv == nil, do: {self_var(), ctx}, else: c(n["__recv"] || recv, ctx)

    # a receiver read through a reader (`klass._find_callbacks.empty?`) is kept,
    # so the write-back is skipped when the call hands it back unchanged
    # (and a constant, whose change can't be kept: see const_changed_error)
    {orig, rq} =
      cond do
        match?(%{"type" => "call_node"}, recv) and n["__recv"] == nil and through_reader?(recv) and not RuBEAM.Mutation.fresh_value?(recv) ->
          o = tmp()
          {{o, rq}, o}

        m.self and match?(%{"type" => t} when t in ["constant_read_node", "constant_path_node"], recv) and n["__recv"] == nil ->
          o = tmp()
          {{o, rq}, o}

        # see `given` below
        ivar_moves?(recv, ctx) and n["__recv"] == nil ->
          o = tmp()
          {{o, rq}, o}

        true ->
          {nil, rq}
      end

    # a block that breaks out of the call ends it without the callee's
    # {value, receiver, inout args}: the receiver and arguments are held first,
    # and a break gives them back as they were (Ruby keeps what the callee
    # changed before the break; here those changes are lost: a holder's aren't)
    {broke_pre, rq, aq, kw, bq, broke} =
      if tag != nil and flag?({:break, tag}) do
        rt = tmp()
        # (not the block, which a break doesn't need: it may refer to the slot
        # of the variables it changes, made right before the call)
        {pre, aq, kw, _} = once(aq, kw, nil)
        # (nil for a position past the arguments: the name's method that changes it takes more of them)
        outs = Enum.map(m.inout, &if(is_list(aq), do: Enum.at(aq, &1), else: quote(do: Enum.at(unquote(aq), unquote(&1)))))
        {[quote(do: unquote(rt) = unquote(rq)) | pre], rt, aq, kw, bq, {rt, outs}}
      else
        {[], rq, aq, kw, bq, nil}
      end

    hidden? =
      recv != nil and recv["type"] != "self_node" and not is_map_key(recv, "__own") and is_list(aq) and Enum.all?(m.inout, &(&1 >= -length(aq))) and
        (hidden(ctx, name) != [] or is_map_key(ctx.hidden, {:s, name}))

    # (the block is named inside the call: see above)
    {broke_pre, rq, aq, kw, bq, blk_pre} =
      if hidden? do
        {o, {pre, aq, kw, _}, {blk_pre, [], nil, bq}} = {tmp(), once(aq, kw, nil), once([], nil, bq)}
        {broke_pre ++ [quote(do: unquote(o) = unquote(rq)) | pre], o, aq, kw, bq, blk_pre}
      else
        {broke_pre, rq, aq, kw, bq, []}
      end

    # `@h.fetch(k) { @h[k] = 1 }`: the block writes the receiver's variable, and
    # the call hands back what it was given, which mustn't undo that. So what it
    # was given is held, and only a receiver the call changed is stored.
    # (On a holder anything the call runs may have changed the ivar, a block
    # passed on as well: `@env.fetch(name, &block)`, Rack's fetch_header)
    {broke_pre, rq, given} =
      cond do
        ivar_moves?(recv, ctx) and (orig != nil or var_q?(rq)) -> {broke_pre, rq, if(orig, do: elem(orig, 0), else: rq)}
        not block_writes?(recv, n["block"]) -> {broke_pre, rq, nil}
        broke != nil -> {broke_pre, rq, rq}
        true -> (g = tmp(); {broke_pre ++ [quote(do: unquote(g) = unquote(rq))], g, g})
      end

    call =
      cond do
        # in a reopened builtin (Object, Kernel…) self may be a raw value (1, "x"):
        # an object dispatches through its module, anything else through RT
        recv == nil and ctx.kind == :instance and Values.builtin?(ctx.class) and m.inout == [] and
            find_method(ctx, ctx.class, name) != nil ->
          {pre, aq, kw, bq} = once(aq, kw, bq)

          block(pre ++ [quote do
            case rb_self do
              %RuBEAM.Obj{mod: mm} when mm != nil -> mm.unquote(fname(name))(rb_self, unquote(aq), unquote(kw), unquote(bq))
              _ -> {RT.call(env(), rb_self, unquote(name_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq)), rb_self, []}
            end
          end])

        # (the same, with arguments that come back)
        recv == nil and ctx.kind == :instance and Values.builtin?(ctx.class) and find_method(ctx, ctx.class, name) != nil ->
          {pre, aq, kw, bq} = once(aq, kw, bq)
          static = self_static(ctx, name, aq, kw, bq)

          block(pre ++ [quote do
            case rb_self do
              %RuBEAM.Obj{} -> unquote(static)
              _ -> RT.ext_name_mcall(rb_self, unquote(fname(name)), unquote(name_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq), unquote(m.inout), false, env())
            end
          end])

        recv == nil and ctx.kind == :instance and find_method(ctx, ctx.class, name) != nil ->
          self_static(ctx, name, aq, kw, bq)

        recv == nil and ctx.kind == :class and find_method(ctx, ctx.class, name, :smethods) != nil ->
          {_, owner} = find_method(ctx, ctx.class, name, :smethods)

          # a subclass overriding it (`valid_options` per association builder): self's own
          if Enum.any?(subclasses(ctx, ctx.class), &match?({_, o} when o.name != owner.name, find_method(ctx, &1, name, :smethods))),
            do: self_class_dispatch(ctx, name, aq, kw, bq, &quote(do: RT.mcall(env(), rb_self, unquote(name), unquote(&1), unquote(&2), unquote(&3), unquote(m.inout)))),
            else: target_call(owner.mod, sname(name), owner.smethods[name], [self_var(), aq, kw, bq])

        recv == nil and Map.has_key?(ctx.top, name) ->
          target_call(ctx.main, fname(name), ctx.top[name], [self_var(), aq, kw, bq])

        # `Mime[x]`, `IsolatedExecutionState[:k]`: a class's own method
        (c = recv && class_receiver(recv, ctx)) && find_method(ctx, c, name, :smethods) != nil ->
          {_, owner} = find_method(ctx, c, name, :smethods)
          target_call(owner.mod, sname(name), owner.smethods[name], [{:class, c}, aq, kw, bq])

        # `Concurrent::Map.new`, the class without its own `new`: built directly,
        # as a call of a name that can't mutate would be (RT.mcall looked it up,
        # then Interpreter.call again); arguments come back as they went
        # (core classes other than these are the runtime's: `Module.new`, `Class.new`, `Struct.new`)
        (c = recv && class_receiver(recv, ctx)) && name == "new" && is_list(aq) &&
            (c in ~w(Hash Array String Object Range Proc Regexp) or not Values.builtin?(c)) &&
            Enum.all?(m.inout, &(&1 >= -length(aq))) ->
          {pre, aq, kw, bq} = once(aq, kw, bq)
          # (a position past the arguments, `initialize(a, b, c = [])` changing
          # c, called with two: nothing of the caller's to hand back)
          outs = Enum.map(m.inout, &Enum.at(aq, &1))

          made =
            if c in ~w(Hash Array String Object Range Proc Regexp),
              do: quote(do: RuBEAM.Interpreter.construct(unquote(c), unquote(aq), unquote(kw), unquote(bq), env())),
              else: class_call(c, "new", aq, kw, bq, ctx)

          block(pre ++ [quote(do: {unquote(made), {:class, unquote(c)}, unquote(outs)})])

        true ->
          cond do
            late?(ctx, name) ->
              quote(do: RT.late_mcall(env(), unquote(rq), unquote(name), unquote(aq), unquote(kw), unquote(bq), unquote(m.inout)))

            name in @core_names ->
              quote(do: RT.mcall_core(env(), unquote(rq), unquote(name), unquote(aq), unquote(kw), unquote(bq), unquote(m.inout)))

            MapSet.member?(ctx.ext_names, name) ->
              quote do
                RT.ext_name_mcall(unquote(rq), unquote(fname(name)), unquote(String.to_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq), unquote(m.inout),
                  unquote(RuBEAM.Builtins.mutator?(name)), env())
              end

            true ->
              generic = fn r, aq, kw, bq ->
                quote do
                  RT.obj_value_mcall(unquote(r), unquote(fname(name)), unquote(String.to_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq), unquote(m.inout),
                    unquote(RuBEAM.Builtins.mutator?(name)), env())
                end
              end

              # a class held in a variable (`klass.primary_key`): its own method,
              # called directly as `Post.primary_key` is (it hands back the
              # class, which a call can't change)
              case class_targets(ctx, name, true) do
                [] ->
                  generic.(rq, aq, kw, bq)

                groups ->
                  r = tmp()
                  {pre, aq, kw, bq} = once(aq, kw, bq)

                  clauses =
                    Enum.flat_map(groups, fn {owner, cs} ->
                      call = target_call(owner.mod, sname(name), owner.smethods[name], [r, aq, kw, bq])
                      quote(do: ({:class, c} when c in unquote(cs) -> unquote(call)))
                    end)

                  other = quote(do: (_ -> unquote(generic.(r, aq, kw, bq))))
                  block([quote(do: unquote(r) = unquote(rq)) | pre] ++ [{:case, [], [r, [do: clauses ++ other]]}])
              end
          end
      end

    call =
      if hidden?,
        do: block(blk_pre ++ [guard_hidden(rq, call, ctx, name, aq, kw, bq, fn q -> quote(do: {unquote(setter_value(name, aq, q)), unquote(rq), unquote(Enum.map(m.inout, &Enum.at(aq, &1)))}) end)]),
        else: call

    {ret, new} = {tmp(), tmp()}
    out_vars = Enum.map(m.inout, fn _ -> tmp() end)
    on_break = if broke, do: fn val -> {r0, outs} = broke; quote(do: {unquote(val), unquote(r0), unquote(outs)}) end
    head = block(broke_pre ++ [quote(do: {unquote(ret), unquote(new), unquote(out_vars)} = unquote(with_break(call, tag, on_break)))])

    # a setter may be some class's attr_writer (which updates its receiver)
    # even where the table only knows another class's `x=` mutating its argument
    setter? = String.ends_with?(name, "=") and name not in ["==", "!=", "<=", ">=", "==="] and
                (recv == nil or recv["type"] in ["self_node", "local_variable_read_node", "instance_variable_read_node"])

    self_upd =
      if m.self or setter? do
        case recv do
          %{"type" => "local_variable_read_node", "name" => l} ->
            if MapSet.member?(ctx.captured, l),
              do: [quote(do: if(unquote(new) !== unquote(given || v(l)), do: RT.captured_error(unquote(l))))],
              else: [if(given,
                do: quote(do: unquote(v(l)) = if(unquote(new) === unquote(given), do: unquote(v(l)), else: (RT.one_changed!(unquote(given), unquote(v(l)), unquote(name)); unquote(revec(l, new, ctx))))),
                else: quote(do: unquote(v(l)) = unquote(revec(l, new, ctx))))]

          # where ivars can't be assigned, only a call that really changed the
          # value is an error: the by-name guess (`sort_by` mutates in some
          # class) mustn't reject `@parts.sort_by { … }` on a Hash
          %{"type" => "instance_variable_read_node", "name" => iv} ->
            if (ctx.init? or ctx.mut?) and ctx.kind == :instance and not (ctx.in_block and not ctx.self_boxed) do
              {cur, _} = node("instance_variable_read_node", recv, ctx)
              set = elem(set_receiver_ivar(n, iv, new, ctx), 0)
              # (`@c.each { @c.n += 1 }`, as above)
              set = if given && block_writes?(recv, n["block"]), do: block([quote(do: RT.one_changed!(unquote(given), unquote(cur), unquote(name))), set]), else: set
              [unless_holder(new, given || cur, set)]
            else
              {cur, _} = node("instance_variable_read_node", recv, ctx)
              [quote(do: if(not unquote(holder_q(new)) and unquote(new) !== unquote(given || cur), do: unquote(elem(set_receiver_ivar(n, iv, new, ctx), 0))))]
            end

          r when r == nil or :erlang.map_get("type", r) == "self_node" ->
            if (ctx.init? or ctx.mut?) and ctx.kind == :instance, do: [quote(do: rb_self = unquote(new))], else: []

          # `record.errors.add(x)`: back through the reader (see rebind_receiver)
          %{"type" => "call_node"} = r ->
            if through_reader?(r) and not RuBEAM.Mutation.fresh_value?(r) do
              {oq, _} = c(r["receiver"] || %{"type" => "self_node", "line" => r["line"]}, ctx)
              outer = holder_or(new, oq, back_call(r, oq, quote(do: unquote(new)), :maybe, name))

              outer =
                case orig do
                  {o, _} -> quote(do: if(unquote(new) === unquote(o), do: {nil, unquote(oq), :same}, else: unquote(outer)))
                  nil -> outer
                end
              {upd, _} = rebind_receiver(r["receiver"], r["name"] <> "=", outer, n, ctx)
              [upd]
            else
              cond do
                index_through_reader?(r) ->
                  [key] = r["arguments"]["arguments"]
                  {cq, _} = c(r["receiver"], ctx)
                  {kq, _} = c(key, ctx)
                  outer = quote(do: RT.write_index(env(), unquote(cq), unquote(kq), unquote(new), :maybe))
                  {upd, _} = rebind_receiver(r["receiver"], "[]=", outer, n, ctx)
                  [upd]

                # `Thread.current[:evs] << e` (lowered to Thread.__tl_get): back under its key
                match?(%{"name" => "__tl_get", "receiver" => %{"type" => "constant_read_node", "name" => "Thread"},
                         "arguments" => %{"arguments" => [_]}}, r) and RuBEAM.Mutation.plain_key?(hd(r["arguments"]["arguments"])) ->
                  {kq, _} = c(hd(r["arguments"]["arguments"]), ctx)
                  [quote(do: RuBEAM.Native.Server.pput(unquote(kq), unquote(new)))]

                true ->
                  []
              end
            end

          # `RENDERERS.target = @all`: the constant's object changed, so the
          # constant is written back (every process sees it, as in Ruby; a
          # write makes the VM scan every process, so not per request)
          %{"type" => t} when t in ["constant_read_node", "constant_path_node"] and orig != nil ->
            {o, q} = orig

            case q do
              # ENV, in a program with a `[]=` of its own
              {{:., _, [_, :os_env]}, _, []} ->
                [quote(do: if(unquote(new) !== unquote(o), do: RT.os_env_write(unquote(o), unquote(new))))]

              {{:., _, [_, :argv]}, _, []} ->
                [quote(do: if(unquote(new) !== unquote(o), do: RT.argv_write(unquote(new))))]

              {{:., _, [_, :const_get]}, _, [main, full]} when is_binary(full) ->
                [quote(do: if(unquote(new) !== unquote(o), do: RT.const_write_back(unquote(main), unquote(full), unquote(new))))]

              _ ->
                [quote(do: if(unquote(new) !== unquote(o), do: RT.const_changed_error(unquote(name))))]
            end

          _ ->
            []
        end
      else
        []
      end

    out_upd =
      m.inout
      |> Enum.with_index()
      |> Enum.flat_map(fn {pos, k} ->
        got = Enum.at(out_vars, k)

        case RuBEAM.Mutation.arg_at(n, pos) do
          %{"type" => "local_variable_read_node", "name" => l} = a ->
            back = if MapSet.member?(ctx.vecs, l), do: quote(do: RT.to_vec(unquote(got))), else: unvec_q(got)
            own = if MapSet.member?(ctx.captured, l), do: [], else: [quote(do: unquote(v(l)) = unquote(back))]
            own ++ reader_back(a["__orig"], got, name, n, ctx)

          %{"type" => "instance_variable_read_node", "name" => iv} = arg ->
            if (ctx.init? or ctx.mut?) and ctx.kind == :instance and not (ctx.in_block and not ctx.self_boxed) do
              set = elem(set_ivar(iv, unvec_q(got), ctx), 0)
              [if(held_args[pos], do: unless_holder(unvec_q(got), held_args[pos], set), else: set)]
            else
              # only an argument that really changed is an error to write back
              cur = held_args[pos] || elem(node("instance_variable_read_node", arg, ctx), 0)
              val = unvec_q(got)
              [quote(do: if(unquote(val) !== unquote(cur), do: unquote(elem(set_ivar(iv, val, ctx), 0))))]
            end

          # `validator.validate(self)` updating the record
          %{"type" => "self_node"} ->
            if (ctx.init? or ctx.mut?) and ctx.kind == :instance, do: [quote(do: rb_self = unquote(got))], else: []

          %{"type" => "call_node"} = r ->
            reader_back(r, got, name, n, ctx)

          _ ->
            []
        end
      end)

    slow = block([head] ++ self_upd ++ out_upd ++ [quote(do: _ = unquote(out_vars)), ret])
    done = (core_read(call, name, slow, orig) || core_blank(call, name, slow, ctx) || slow) |> obj_direct(ctx)
    hold = if orig, do: [quote(do: unquote(elem(orig, 0)) = unquote(elem(orig, 1)))], else: []
    # (an ivar is read after the arguments, which may change it: args_first)
    before = if ivar_moves?(recv, ctx), do: args_pre ++ hold, else: hold ++ args_pre
    {if(before == [], do: done, else: block(before ++ [done])), ctx}
  end

  # Can an ivar change while a call it is given to runs, other than by what the
  # call hands back? A holder's (whatever the call reaches may have the holder),
  # and a class's.
  defp ivar_moves?(%{"type" => "instance_variable_read_node"}, ctx), do: ctx.kind != :instance or RuBEAM.Holder.mode()
  defp ivar_moves?(_, _), do: false

  # `app.call(@env)`: what the app changed in @env itself mustn't be undone by the
  # @env the call hands back. So the arguments the call may change are held, as a
  # receiver is, and only one it changed is stored: {code before, args, %{position => held}}
  defp hold_ivar_args(n, m, pre, aq, ctx) when is_list(aq) do
    Enum.reduce(m.inout, {pre, aq, %{}}, fn pos, {pre, aq, held} ->
      q = Enum.at(aq, pos)

      cond do
        q == nil or not ivar_moves?(RuBEAM.Mutation.arg_at(n, pos), ctx) -> {pre, aq, held}
        # (named by args_first: read after the arguments that follow it too)
        var_q?(q) ->
          {read, rest} = Enum.split_with(pre, &match?({:=, _, [^q, _]}, &1))
          {rest ++ read, aq, Map.put(held, pos, q)}

        true -> (t = tmp(); {pre ++ [quote(do: unquote(t) = unquote(q))], List.replace_at(aq, pos, t), Map.put(held, pos, t)})
      end
    end)
  end

  defp hold_ivar_args(_, _, pre, aq, _), do: {pre, aq, %{}}

  defp block_writes?(%{"type" => "local_variable_read_node", "name" => l}, %{"type" => "block_node"} = b), do: MapSet.member?(assigned(b), l)
  defp block_writes?(%{"type" => "instance_variable_read_node"}, %{"type" => "block_node"} = b), do: MapSet.member?(assigned(b), "__self__")
  defp block_writes?(_, _), do: false

  # `build_joins(arel.join_sources)`: a changed argument goes back through the
  # reader, like a receiver
  defp reader_back(%{"type" => "call_node", "receiver" => %{"type" => rt}} = r, got, name, n, ctx)
       when rt in ["local_variable_read_node", "instance_variable_read_node"] do
    if through_reader?(r) and not RuBEAM.Mutation.fresh_value?(r) do
      {oq, _} = c(r["receiver"], ctx)
      outer = holder_or(got, oq, back_call(r, oq, quote(do: RT.unvec(unquote(got))), :maybe, name))
      {upd, _} = rebind_receiver(r["receiver"], r["name"] <> "=", outer, n, ctx)
      [upd]
    else
      []
    end
  end

  defp reader_back(_, _, _, _, _), do: []

  # `x.blank?`, `x.present?`: ActiveSupport defines them on every core class,
  # and some class's (a Relation's) loads and keeps its records, so every call
  # went through the mutating protocol. While the core classes' are still
  # ActiveSupport's own, a core value is answered here
  @blank_classes ~w(NilClass FalseClass TrueClass String Array Hash Symbol Integer Float)

  defp core_blank(call, name, slow, ctx) when name in ["blank?", "present?"] do
    rq =
      case call do
        {{:., _, [{:__aliases__, _, [:RT]}, :obj_value_mcall]}, _, [rq, _, _, _, [], nil, nil | _]} -> rq
        {{:., _, [{:__aliases__, _, [:RT]}, :mcall]}, _, [_env, rq, _, [], nil, nil | _]} -> rq
        _ -> nil
      end

    if rq != nil and blank_lowerable?(ctx) do
      rt = tmp()
      res = tmp()
      x = tmp()
      kept = rebound(slow)

      # the slow block reads the receiver again: through the temp
      slow =
        Macro.prewalk(slow, fn
          ^call -> put_elem(call, 2, List.replace_at(elem(call, 2), if(match?({{:., _, [_, :mcall]}, _, _}, call), do: 1, else: 0), rt))
          y -> y
        end)

      blank = quote(do: RT.blank?(unquote(x)))
      v = if name == "blank?", do: blank, else: quote(do: not unquote(blank))

      block([
        quote(do: unquote(rt) = unquote(rq)),
        quote do
          {unquote(res), unquote_splicing(kept)} =
            case unquote(rt) do
              unquote(x) when not is_map(unquote(x)) and not is_function(unquote(x)) and
                                (unquote(x) in [nil, true, false] or is_binary(unquote(x)) or is_list(unquote(x)) or is_number(unquote(x)) or
                                   (is_tuple(unquote(x)) and elem(unquote(x), 0) in [:hash, :dhash, :mhash, :sym])) ->
                {unquote(v), unquote_splicing(kept)}

              _ ->
                unquote(res) = unquote(slow)
                {unquote(res), unquote_splicing(kept)}
            end
        end,
        res
      ])
    end
  end

  defp core_blank(_, _, _, _), do: nil

  defp blank_lowerable?(ctx) do
    key = {:rubeam_blank_lowerable, ctx.main}

    case Process.get(key) do
      nil ->
        ok =
          for c <- @blank_classes, n <- ["blank?", "present?"] do
            Enum.find_value(chain(ctx, c), fn info -> info.methods[n] end)
          end
          |> Enum.all?(fn
            %{"line" => l} -> match?({f, _} when is_binary(f), RuBEAM.Loader.decode_line(l)) and String.ends_with?(RuBEAM.Loader.gem_file(elem(RuBEAM.Loader.decode_line(l), 0)), "active_support/core_ext/object/blank.rb")
            _ -> false
          end)

        Process.put(key, ok)
        ok

      ok ->
        ok
    end
  end

  # --- calls on typed instance variables ---------------------------------------
  # `@symbols_set.include?(s)`, where `@symbols_set` only ever holds a Set and
  # Set#include? changes nothing: a direct call whose receiver and arguments
  # aren't stored back, though some other class's `include?` changes them

  # the method a class's instances answer `name` with: {:def, def}, :builtin
  # (a core value's own method), or :unknown (a method defined at run time, as
  # ActiveRecord's attribute methods are)
  defp ivar_resolver(classes) do
    ctx = %{classes: classes}
    builtin_mods = for m <- ["Enumerable", "Comparable"], info = classes[m], do: info

    fn c, name ->
      infos = chain(ctx, c) ++ if(Values.builtin?(c), do: builtin_mods, else: [])

      found =
        Enum.find_value(infos, fn info ->
          cond do
            Map.has_key?(info.methods, name) -> {:def, info.methods[name], info.name}
            List.keymember?(info.attrs, name, 0) -> :attr
            true -> nil
          end
        end)

      case found do
        {:def, %{"type" => "def_node"} = d, owner} -> {:def, d, owner}
        {:def, _, _} -> :unknown
        :attr -> :builtin
        # (a subclass of a core class, `Rack::Headers < Hash`: the core's)
        nil -> if Values.builtin?(c) or Enum.any?(infos, &Values.builtin?(&1.name)), do: :builtin, else: :unknown
      end
    end
  end

  # (the resolver is made where it's used: a closure over the class table in
  # ctx would be copied with it, unshared, wherever ctx goes)
  defp typed_read?(%{"receiver" => r, "block" => nil} = n, %{ityping: t} = ctx)
       when t != nil and ctx.class != nil and
              (r == nil or :erlang.map_get("type", r) in ["instance_variable_read_node", "local_variable_read_node", "self_node", "constant_read_node"]),
       do: RuBEAM.Mutation.typed_effect(n, %{ivars: t.ivars, resolve: ivar_resolver(ctx.classes)}, t.effects, ctx.class, ctx.def_key) == {false, []}

  defp typed_read?(_, _), do: false

  defp c_typed_ivar_call(n, ctx) do
    name = n["name"]
    # (a bare `empty?` in `class String` is a call on self)
    n = if n["receiver"] == nil, do: Map.put(n, "receiver", %{"type" => "self_node", "line" => n["line"]}), else: n
    iv = n["receiver"]["name"] || "self"

    types =
      case n["receiver"] do
        %{"type" => "instance_variable_read_node"} -> RuBEAM.Compiler.IvarTypes.type_of(ctx.ityping.ivars, ctx.class, iv)
        %{"type" => "self_node"} -> RuBEAM.Compiler.IvarTypes.self_type(ctx.ityping.ivars, ctx.class)
        %{"type" => "constant_read_node"} -> RuBEAM.Compiler.IvarTypes.const_type(ctx.ityping.ivars, ctx.class, iv)
        _ -> RuBEAM.Compiler.IvarTypes.param_type(ctx.ityping.ivars, ctx.class, ctx.def_key, iv)
      end

    m = ctx.mut[name]
    {aq, kw, ctx} = c_args(n["arguments"], ctx)
    {rq, ctx} = c(n["receiver"], ctx)
    {pre, aq, kw, nil} = once(aq, kw, nil)
    r = tmp()

    direct =
      for c <- Enum.sort(types), match?({:method, _}, find_method(ctx, c, name)), reduce: %{} do
        acc -> Map.update(acc, elem(find_method(ctx, c, name), 1), [c], &[c | &1])
      end
      |> Enum.flat_map(fn {owner, cs} ->
        call = target_call(owner.mod, fname(name), owner.methods[name], [r, aq, kw, nil])
        {pat, guard} = class_in(ctx, cs)
        quote(do: (unquote(pat) when unquote(guard) -> elem(unquote(call), 0)))
      end)

    # a core value (no method of its own here: the analysis resolved `name` to
    # the builtin, which changes nothing) is called as the builtin, as
    # RT.obj_value_mcall would
    resolve = ivar_resolver(ctx.classes)
    x = tmp()
    cargs = if kw == nil, do: aq, else: quote(do: RuBEAM.Interpreter.with_kw(unquote(aq), unquote(kw)))

    core =
      for {c, guard} <- [{"Hash", quote(do: is_tuple(unquote(x)) and elem(unquote(x), 0) in [:hash, :dhash, :mhash])},
                         {"Array", quote(do: is_list(unquote(x)))},
                         {"String", quote(do: is_binary(unquote(x)))},
                         {"Regexp", quote(do: is_tuple(unquote(x)) and elem(unquote(x), 0) == :regex)},
                         {"Symbol", quote(do: is_tuple(unquote(x)) and elem(unquote(x), 0) == :sym)},
                         {"Integer", quote(do: is_integer(unquote(x)))},
                         {"Float", quote(do: is_float(unquote(x)))}],
          MapSet.member?(types, c),
          resolve.(c, name) == :builtin and not RuBEAM.Builtins.mutator?(name) do
        read =
          case rq do
            # (a constant: its map, when it has one)
            {{:., _, [{:__aliases__, _, [:RT]}, :const_get]}, _, [mq, nq]}
            when c == "Hash" and is_binary(nq) and kw == nil and is_list(aq) and name in ~w([] fetch key? has_key? include? member?) ->
              quote(do: RT.const_hash(unquote(mq), unquote(nq), unquote(x), unquote(String.to_atom(name)), unquote(name), unquote(aq), env()))

            _ ->
              core_typed(c, name, x, aq, kw, cargs)
          end

        quote(do: (unquote(x) when unquote(guard) -> unquote(read)))
      end
      |> Enum.flat_map(& &1)

    generic =
      cond do
        name in @core_names -> quote(do: RT.mcall_core(env(), unquote(r), unquote(name), unquote(aq), unquote(kw), nil, unquote(m.inout)))
        MapSet.member?(ctx.ext_names, name) ->
          quote(do: RT.ext_name_mcall(unquote(r), unquote(fname(name)), unquote(String.to_atom(name)), unquote(name), unquote(aq), unquote(kw), nil, unquote(m.inout), unquote(RuBEAM.Builtins.mutator?(name)), env()))
        # (core_read and core_blank match this call's arguments by position)
        late?(ctx, name) -> quote(do: RT.late_mcall(env(), unquote(r), unquote(name), unquote(aq), unquote(kw), nil, unquote(m.inout)))
        true -> quote(do: RT.obj_value_mcall(unquote(r), unquote(fname(name)), unquote(String.to_atom(name)), unquote(name), unquote(aq), unquote(kw), nil, unquote(m.inout), unquote(RuBEAM.Builtins.mutator?(name)), env()))
      end

    other = quote do
      _ -> RT.typed_unchanged!(unquote(generic), unquote(r), unquote(aq), unquote(m.inout), unquote(iv), unquote(name))
    end

    {block(pre ++ [quote(do: unquote(r) = unquote(rq)), {:case, [], [r, [do: direct ++ core ++ other]]}]), ctx}
  end

  # (1 and 1.0 are two keys: Values.h_pair. Text and a symbol are only themselves)
  defp pair_of(p, k) do
    if const_q?(k) and not is_number(k),
      do: quote(do: List.keyfind(unquote(p), unquote(k), 0)),
      else: quote(do: RuBEAM.Values.h_pair(unquote(p), unquote(k)))
  end

  # A key that isn't in the hash as it is, looked up inline: an object (or an
  # Array, which may hold one) may have its own eql?, and 0.0 is -0.0, which the library asks
  defp own_miss(k, other, h, name, args) do
    if const_q?(k) and not is_float(k) do
      other
    else
      quote do
        if is_map(unquote(k)) or is_list(unquote(k)) or is_float(unquote(k)) or (is_tuple(unquote(k)) and elem(unquote(k), 0) == :range),
          do: RuBEAM.Builtins.call(unquote(h), unquote(String.to_atom(name)), unquote(name), unquote(args), nil, env()),
          else: unquote(other)
      end
    end
  end

  # a typed core receiver's read, inline where core_read would inline it
  defp core_typed("Array", "[]", x, [k], nil, _), do: quote(do: (if is_integer(unquote(k)), do: RT.list_at(unquote(x), unquote(k)), else: RuBEAM.Builtins.call(unquote(x), :"[]", "[]", [unquote(k)], nil, env())))
  defp core_typed("Hash", "[]", x, [k], nil, cargs) do
    quote do
      case unquote(x) do
        {:hash, p} ->
          case unquote(pair_of(quote(do: p), k)) do
            {_, v} -> v
            nil -> unquote(own_miss(k, nil, x, "[]", [k]))
          end

        {:mhash, m, _} ->
          case :maps.find(unquote(k), m) do
            {:ok, v} -> v
            :error -> unquote(own_miss(k, nil, x, "[]", [k]))
          end

        _ ->
          RuBEAM.Builtins.call(unquote(x), :"[]", "[]", unquote(cargs), nil, env())
      end
    end
  end

  defp core_typed("Array", n, x, [], nil, _) when n in ["size", "length"], do: quote(do: length(unquote(x)))
  defp core_typed("Array", "empty?", x, [], nil, _), do: quote(do: unquote(x) == [])

  defp core_typed("Array", "fetch", x, [k, d], nil, cargs),
    do: quote(do: (if is_integer(unquote(k)), do: RT.list_fetch(unquote(x), unquote(k), unquote(d)), else: RuBEAM.Builtins.call(unquote(x), :fetch, "fetch", unquote(cargs), nil, env())))

  defp core_typed("Hash", "fetch", x, [k, d], nil, cargs) do
    quote do
      case unquote(x) do
        {:hash, p} ->
          case unquote(pair_of(quote(do: p), k)) do
            {_, v} -> v
            nil -> unquote(own_miss(k, d, x, "fetch", cargs))
          end

        {:mhash, m, _} ->
          case :maps.find(unquote(k), m) do
            {:ok, v} -> v
            :error -> unquote(own_miss(k, d, x, "fetch", cargs))
          end

        _ ->
          RuBEAM.Builtins.call(unquote(x), :fetch, "fetch", unquote(cargs), nil, env())
      end
    end
  end

  defp core_typed("Hash", n, x, [k], nil, _) when n in ["key?", "has_key?", "include?", "member?"] do
    quote do
      case unquote(x) do
        {:hash, p} -> unquote(pair_of(quote(do: p), k)) != nil or unquote(own_miss(k, false, x, n, [k]))
        {:mhash, m, _} -> is_map_key(m, unquote(k)) or unquote(own_miss(k, false, x, n, [k]))
        _ -> RuBEAM.Builtins.call(unquote(x), unquote(String.to_atom(n)), unquote(n), [unquote(k)], nil, env())
      end
    end
  end

  defp core_typed("Hash", n, x, [], nil, cargs) when n in ["size", "length", "empty?"] do
    test = if n == "empty?", do: quote(do: p == []), else: quote(do: length(p))

    quote do
      case unquote(x) do
        {:hash, p} -> unquote(test)
        _ -> RuBEAM.Builtins.call(unquote(x), unquote(String.to_atom(n)), unquote(n), unquote(cargs), nil, env())
      end
    end
  end
  defp core_typed(_, name, x, _, _, cargs), do: quote(do: RuBEAM.Builtins.call(unquote(x), unquote(String.to_atom(name)), unquote(name), unquote(cargs), nil, env()))

  # `x[k]`, `x.size`, `x.key?(k)`, `x.empty?` where some class's method of the
  # name mutates: on a plain Hash or Array (whose methods of these names are
  # sealed) it's a read, with nothing to rebind
  @core_reads %{"[]" => 1, "size" => 0, "length" => 0, "empty?" => 0, "key?" => 1, "has_key?" => 1, "member?" => 1, "include?" => 1, "fetch" => 2}

  # (arguments: receiver, fun, name as an atom, name, args, kw, block, …)
  defp core_read({{:., _, [{:__aliases__, _, [:RT]}, :obj_value_mcall]}, _, [rq, _, _, _, aq, nil, nil | _]}, name, slow, orig)
       when is_map_key(@core_reads, name) and is_list(aq) do
    # (a receiver or argument read as a literal nil may be a variable not bound
    # yet, `coder = Coder.new { coder.dump(x) }`, which the slow path binds and
    # the fast one couldn't hand back)
    if length(aq) == @core_reads[name] and rq != nil and nil not in aq and Enum.all?(aq, &(not match?({:splat, _}, &1))) do
      {pre, [rt | args]} =
        Enum.map_reduce([rq | aq], [], fn q, pre ->
          if const_q?(q) or var_q?(q), do: {q, pre}, else: (t = tmp(); {t, pre ++ [quote(do: unquote(t) = unquote(q))]})
        end)
        |> then(fn {items, pre} -> {pre, items} end)

      # the slow block reads the receiver and arguments again: through the temps
      slow = Macro.prewalk(slow, fn
        {{:., _, [{:__aliases__, _, [:RT]}, :obj_value_mcall]} = f, m, [^rq, fun, ma, nm, ^aq | rest]} -> {f, m, [rt, fun, ma, nm, args | rest]}
        x -> x
      end)

      kept = rebound(slow)
      {p, l} = {tmp(), tmp()}
      res = tmp()
      # (a large hash, Values.mh: the Rack env past its first writes)
      mm = tmp()

      clauses =
        case {name, args} do
          {"[]", [k]} ->
            look =
              case const_source(rq, orig) do
                # (a constant: a large one is indexed)
                {{:., _, [{:__aliases__, _, [:RT]}, :const_get]}, _, [mq, nq]} when is_binary(nq) ->
                  quote(do: RT.const_aref(unquote(mq), unquote(nq), unquote(p), unquote(k)))

                _ ->
                  quote do
                    case unquote(pair_of(p, k)) do
                      {_, v} -> v
                      nil -> unquote(own_miss(k, nil, {:hash, p}, "[]", [k]))
                    end
                  end
              end

            quote do
              {:hash, unquote(p)} -> {unquote(look), unquote_splicing(kept)}
              {:mhash, unquote(mm), _} = h ->
                {case :maps.find(unquote(k), unquote(mm)) do
                   {:ok, v} -> v
                   :error -> unquote(own_miss(k, nil, quote(do: h), "[]", [k]))
                 end, unquote_splicing(kept)}

              unquote(l) when is_list(unquote(l)) and is_integer(unquote(k)) -> {RT.list_at(unquote(l), unquote(k)), unquote_splicing(kept)}
            end

          {n, []} when n in ["size", "length"] ->
            quote do
              {:hash, unquote(p)} -> {length(unquote(p)), unquote_splicing(kept)}
              {:mhash, unquote(mm), _} -> {map_size(unquote(mm)), unquote_splicing(kept)}
              unquote(l) when is_list(unquote(l)) -> {length(unquote(l)), unquote_splicing(kept)}
            end

          # (with a default: without one a missing key raises, which the slow path does)
          {"fetch", [k, d]} ->
            quote do
              {:hash, unquote(p)} ->
                {case unquote(pair_of(p, k)) do
                   {_, v} -> v
                   nil -> unquote(own_miss(k, d, {:hash, p}, "fetch", [k, d]))
                 end, unquote_splicing(kept)}

              {:mhash, unquote(mm), _} = h ->
                {case :maps.find(unquote(k), unquote(mm)) do
                   {:ok, v} -> v
                   :error -> unquote(own_miss(k, d, quote(do: h), "fetch", [k, d]))
                 end, unquote_splicing(kept)}

              unquote(l) when is_list(unquote(l)) and is_integer(unquote(k)) -> {RT.list_fetch(unquote(l), unquote(k), unquote(d)), unquote_splicing(kept)}
            end

          {"empty?", []} ->
            quote do
              {:hash, unquote(p)} -> {unquote(p) == [], unquote_splicing(kept)}
              {:mhash, unquote(mm), _} -> {map_size(unquote(mm)) == 0, unquote_splicing(kept)}
              unquote(l) when is_list(unquote(l)) -> {unquote(l) == [], unquote_splicing(kept)}
            end

          {n, [k]} ->
            quote do
              {:hash, unquote(p)} -> {unquote(pair_of(p, k)) != nil or unquote(own_miss(k, false, {:hash, p}, n, [k])), unquote_splicing(kept)}
              {:mhash, unquote(mm), _} = h -> {is_map_key(unquote(mm), unquote(k)) or unquote(own_miss(k, false, quote(do: h), n, [k])), unquote_splicing(kept)}
            end
        end

      other = quote do
        _ -> (unquote(res) = unquote(slow); {unquote(res), unquote_splicing(kept)})
      end

      block(pre ++ [
        quote(do: {unquote(res), unquote_splicing(kept)} = case(unquote(rt), do: unquote(clauses ++ other))),
        res
      ])
    end
  end

  defp core_read(_, _, _, _), do: nil

  # what a receiver held in a temp was read from (orig: {temp, receiver})
  defp const_source(rq, {rq, q}), do: q
  defp const_source(rq, _), do: rq

  # An object calls its class module's function where the call is, not through
  # RT.obj_value_mcall's apply (~70 ns a call). Done last, on the finished code:
  # core_read and core_blank find the calls they rewrite by matching them.
  defp obj_direct(q, ctx) do
    Macro.prewalk(q, fn
      {{:., _, [{:__aliases__, _, [:RT]}, :obj_value_mcall]} = f, meta, [r, fun, ma, nm, aq, kw, bq | rest]} = call ->
        if meta[:rubeam_direct] do
          call
        else
          # (evaluated once each, in the order the call evaluated them)
          {binds, [r, aq, kw, bq]} =
            Enum.map_reduce([r, aq, kw, bq], [], fn x, binds ->
              if simple_q?(x), do: {x, binds}, else: (t = tmp(); {t, binds ++ [quote(do: unquote(t) = unquote(x))]})
            end)
            |> then(fn {items, binds} -> {binds, items} end)

          mod = tmp()
          direct = {{:., [], [mod, fun]}, [], [r, aq, kw, bq]}
          fallback = {f, [rubeam_direct: true] ++ meta, [r, fun, ma, nm, aq, kw, bq | rest]}

          clauses = quote do
            %RuBEAM.Obj{mod: unquote(mod)} when unquote(mod) != nil -> unquote(direct)
            _ -> unquote(fallback)
          end

          # (a method few classes have: called directly, 21 -> 12 ns)
          known = if is_list(aq), do: static_clauses(ctx, nm, :all, [r, aq, kw, bq], hidden(ctx, nm)), else: nil
          block(binds ++ [{:case, [], [r, [do: (known || []) ++ clauses]]}])
        end

      x ->
        x
    end)
  end

  defp simple_q?(l) when is_list(l), do: Enum.all?(l, &(const_q?(&1) or var_q?(&1)))
  defp simple_q?(x), do: const_q?(x) or var_q?(x)

  # the Ruby variables (and self) a block of generated code assigns
  defp rebound(q) do
    {_, vs} =
      Macro.prewalk(q, [], fn
        {:=, _, [lhs, _]} = x, acc ->
          {_, acc} = Macro.prewalk(lhs, acc, fn
            {n, _, c} = v, acc when is_atom(n) and is_atom(c) ->
              s = Atom.to_string(n)
              if s == "rb_self" or String.starts_with?(s, "r_"), do: {v, [v | acc]}, else: {v, acc}
            y, acc -> {y, acc}
          end)
          {x, acc}

        x, acc -> {x, acc}
      end)

    Enum.uniq_by(vs, &elem(&1, 0))
  end

  defp revec(l, q, ctx), do: if(MapSet.member?(ctx.vecs, l), do: quote(do: RT.to_vec(unquote(q))), else: q)

  defp c_self_call(n, ctx) do
    name = n["name"]

    cond do
      name == "block_given?" ->
        {quote(do: rb_blk != nil), ctx}

      name in ["lambda", "proc"] and match?(%{"type" => "block_node"}, n["block"]) ->
        c_block(Map.put(n["block"], "__proc", true), ctx, name == "lambda")

      # `lambda(&:response)`, `proc(&blk)`: what's passed, as it is
      name in ["lambda", "proc"] and n["arguments"] == nil ->
        {q, _, ctx} = if n["block"], do: c_block_arg(n["block"], ctx), else: {nil, nil, ctx}
        {quote(do: unquote(q) || RT.raise_error("ArgumentError", "tried to create Proc object without a block")), ctx}

      # in a class method (boot code): a call on the class (`include Module.new`)
      name in ["include", "private", "attr_reader", "attr_accessor", "attr_writer"] and ctx.kind == :class ->
        c(%{n | "receiver" => %{"type" => "self_node", "line" => n["line"]}}, ctx)

      # in a block, whose self is known only when it runs (`ActiveSupport.on_load(:action_controller)
      # { include app.routes.mounted_helpers }` in an initializer): a call on self
      name in ["attr_reader", "attr_accessor", "attr_writer", "include"] and (ctx.in_block or Map.get(ctx, :self_block) == true) ->
        c(%{n | "receiver" => %{"type" => "self_node", "line" => n["line"]}}, ctx)

      name in ["attr_reader", "attr_accessor", "attr_writer", "private", "include"] ->
        unsupported(n, "#{name} outside a class body")

      true ->
        {aq, kw, ctx} = c_args(pass_vecs(n, ctx), ctx)
        {bq, tag, ctx} = c_block_arg(n["block"], ctx)
        bq = bq || nil
        kw = kw || nil

        call =
          cond do
            # (a self-block has no class: self may be anything)
            ctx.kind == :instance and ctx.class not in [nil | @of_classes_too] and aq == [] and kw == nil and bq == nil and
                Enum.all?(subclasses(ctx, ctx.class), &(&1 in attr_classes(ctx, name))) ->
              ivar_read(quote(do: :erlang.map_get(:ivars, rb_self)), String.to_atom("@" <> name))

            # in a reopened builtin self may be a raw value ("x", nil, [1]): dispatch
            # through the extension table
            ctx.kind == :instance and Values.builtin?(ctx.class) and find_method(ctx, ctx.class, name) != nil ->
              {pre, aq, kw, bq} = once(aq, kw, bq)

              block(pre ++ [quote do
                case rb_self do
                  %RuBEAM.Obj{mod: m} when m != nil -> m.unquote(fname(name))(rb_self, unquote(aq), unquote(kw), unquote(bq))
                  _ -> RT.call(env(), rb_self, unquote(name_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq))
                end
              end])

            ctx.kind == :instance and find_method(ctx, ctx.class, name) != nil ->
              self_static(ctx, name, aq, kw, bq)

            ctx.kind == :class and name == "new" and find_method(ctx, ctx.class, "new", :smethods) == nil ->
              quote(do: RT.new(env(), rb_self, unquote(aq), unquote(kw), unquote(bq)))

            ctx.kind == :class and find_method(ctx, ctx.class, name, :smethods) != nil ->
              {_, owner} = find_method(ctx, ctx.class, name, :smethods)

              # a subclass overriding it (`def self.algo` per digest class): self's own
              overridden? =
                Enum.any?(subclasses(ctx, ctx.class), fn c ->
                  match?({_, o} when o.name != owner.name, find_method(ctx, c, name, :smethods))
                end)

              if overridden?,
                do: self_class_dispatch(ctx, name, aq, kw, bq, &quote(do: RT.call(env(), rb_self, unquote(name_atom(name)), unquote(name), unquote(&1), unquote(&2), unquote(&3)))),
                else: dyn_call(owner.mod, sname(name), [self_var(), aq, kw, bq])

            Map.has_key?(ctx.top, name) ->
              target_call(ctx.main, fname(name), ctx.top[name], [self_var(), aq, kw, bq])

            name in ["raise", "fail", "__raise_caused"] ->
              quote(do: RT.kernel(env(), unquote(name), unquote(aq), unquote(kw), unquote(bq)))

            name == "catch" and match?([{:sym, _}], aq) and bq != nil and kw == nil and not MapSet.member?(ctx.user_names, name) ->
              quote(do: RT.catching(env(), rb_self, unquote(hd(aq)), unquote(bq)))

            name in @kernel ->
              quote(do: RT.kernel(env(), unquote(name), unquote(aq), unquote(kw), unquote(bq)))

            # a builtin of the value self wraps (`default_proc` in a Hash
            # subclass) that no class self may be defines: the builtin, unless a
            # method of the name was defined at run time (static_rest)
            value_self_builtin?(ctx, name) ->
              quote(do: RT.static_rest(env(), rb_self, unquote(String.to_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq)))

            # (`shop_path(shop)` in a view: a route's helper, that no class has as a method)
            ctx.kind == :instance and bq == nil and String.ends_with?(name, "_path") ->
              {pre, aq, kw, nil} = once(aq, kw, nil)
              block(pre ++ [quote(do: RuBEAM.Native.Routes.quick(env(), rb_self, unquote(String.to_atom(name)), unquote(aq), unquote(kw)) ||
                RT.call(env(), rb_self, unquote(name_atom(name)), unquote(name), unquote(aq), unquote(kw), nil))])

            true ->
              quote(do: RT.call(env(), rb_self, unquote(name_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq)))
          end

        {with_break(call, tag), ctx}
    end
  end

  # Inline ivar read: a map pattern match instead of a remote Map.get call.
  defp ivar_read(ivars_q, key) when is_atom(key) do
    val = tmp()
    iv = tmp()
    hit = quote(do: (%{unquote(key) => unquote(val)} -> unquote(val)))

    miss =
      if RuBEAM.Holder.mode(),
        do: quote(do: (unquote(iv) -> RuBEAM.Holder.miss(unquote(iv), unquote(key)))),
        else: quote(do: (_ -> nil))

    {:case, [], [ivars_q, [do: hit ++ miss]]}
  end

  # the write of `@x ||= v` (Holder.memo), or of `@x[k] ||= v` (memo_in)
  defp memo(fun, put \\ :memo) do
    Process.put({__MODULE__, :holder_put}, put)
    fun.()
  after
    Process.delete({__MODULE__, :holder_put})
  end

  defp holder_put, do: Process.get({__MODULE__, :holder_put}, :put)

  # rb_self with an ivar set
  defp ivar_put(key, val_q) do
    if RuBEAM.Holder.mode(),
      do: quote(do: RuBEAM.Holder.unquote(holder_put())(rb_self, unquote(key), unquote(val_q))),
      else: quote(do: %{rb_self | ivars: Map.put(rb_self.ivars, unquote(key), unquote(val_q))})
  end

  # an ivar write where a value object can't have one: a holder's works, as it
  # doesn't change self
  defp ivar_put_or(name, val_q, error_q) do
    if RuBEAM.Holder.mode() do
      quote do
        if RuBEAM.Holder.holder?(rb_self),
          do: (t = unquote(val_q); RuBEAM.Holder.unquote(holder_put())(rb_self, unquote(String.to_atom(name)), t); t),
          else: unquote(error_q)
      end
    else
      error_q
    end
  end

  # on while generating code for a program that has holder classes
  defp holder_mode(ctx), do: RuBEAM.Holder.mode(once_a_program(:holders, fn -> Enum.any?(ctx.classes, fn {_, i} -> "RuBEAM::Holder" in i.includes end) end))

  # (a module's methods may run on either kind of object)
  defp holder_class?(ctx, name) do
    Enum.any?(chain(ctx, name), &("RuBEAM::Holder" in &1.includes))
  end

  # The holder classes whose whole state is the holder's. (An instance of a Hash,
  # Array or String subclass keeps its core value in the object itself.)
  defp plain_holders(classes) do
    ctx = %{classes: classes}
    core? = fn c -> Enum.any?(chain(ctx, c), &(&1.name in ~w(Hash Array String) or &1.sup in ~w(Hash Array String))) end
    for {c, _} <- classes, holder_class?(ctx, c), not core?.(c), into: MapSet.new(), do: c
  end

  defp dyn_call(mod, fun, args), do: {{:., [], [mod, fun]}, [], args}

  defp c_send(n, ctx) do
    name = n["name"]
    recv = n["receiver"]
    arg_nodes = (n["arguments"] && n["arguments"]["arguments"]) || []
    simple = n["block"] == nil and n["safe_navigation"] != true

    cond do
      iter_loop?(n, ctx) ->
        c_iter(n, ctx)

      simple and vec_local?(recv, ctx) and name == "[]" and plain_args(n, 1) ->
        {iq, ctx} = c(hd(arg_nodes), ctx)
        {vget_q(v(recv["name"]), iq), ctx}

      simple and recv != nil and name in ["is_a?", "kind_of?"] and plain_args(n, 1) and
          static_is_a(name, hd(arg_nodes), quote(do: x), ctx) != nil ->
        {rq, ctx} = c(recv, ctx)
        t = tmp()
        {block([quote(do: unquote(t) = unquote(rq)), static_is_a(name, hd(arg_nodes), t, ctx)]), ctx}

      # identity: sealed in every class (RuBEAM.Sealed), so a match. (A value
      # is identical to what has the same contents, as everywhere here.)
      simple and recv != nil and name == "equal?" and plain_args(n, 1) ->
        {rq, ctx} = c(recv, ctx)
        {aq, ctx} = c(hd(arg_nodes), ctx)
        {quote(do: unquote(rq) === unquote(aq)), ctx}

      # `Symbol === key`: as `when Symbol`
      simple and name == "===" and recv != nil and recv["type"] in ["constant_read_node", "constant_path_node"] and plain_args(n, 1) and
          class_test(recv, quote(do: x), ctx) != nil ->
        {aq, ctx} = c(hd(arg_nodes), ctx)
        t = tmp()
        {block([quote(do: unquote(t) = unquote(aq)), class_test(recv, t, ctx)]), ctx}

      simple and vec_local?(recv, ctx) and name in ~w(size length empty?) and arg_nodes == [] ->
        var = v(recv["name"])
        t = tmp()

        {small, large} =
          if name == "empty?",
            do: {quote(do: tuple_size(unquote(t)) == 0), quote(do: elem(unquote(t), 1) == 0)},
            else: {quote(do: tuple_size(unquote(t))), quote(do: elem(unquote(t), 1))}

        q =
          quote do
            case unquote(var) do
              {:vt, unquote(t)} -> unquote(small)
              {:pv, _, _, _} = unquote(t) -> unquote(large)
              _ -> RT.vcall(env(), unquote(var), unquote(name))
            end
          end

        {q, ctx}

      simple and vec_local?(recv, ctx) and name in ~w(first last) and arg_nodes == [] ->
        {quote(do: RT.vcall(env(), unquote(v(recv["name"])), unquote(name))), ctx}

      simple and length(arg_nodes) == 1 and
          (Map.has_key?(@int_ops, name) or Map.has_key?(@cmp_ops, name) or name in ["/", "%"]) and
          not match?(%{"type" => "keyword_hash_node"}, hd(arg_nodes)) ->
        c_binop(name, recv, hd(arg_nodes), ctx)

      simple and arg_nodes == [] and name == "!" ->
        {q, ctx} = c(recv, ctx)
        {quote(do: !unquote(q)), ctx}

      simple and arg_nodes == [] and name == "-@" and ty(recv, ctx) in [:int, :float] ->
        {q, ctx} = c(recv, ctx)
        {quote(do: -unquote(q)), ctx}

      true ->
        {rq, ctx} = c(recv, ctx)
        {aq, kw, ctx} = c_args(n["arguments"], ctx)
        {bq, tag, ctx} = c_block_arg(n["block"], ctx)
        r = tmp()

        call =
          case class_receiver(recv, ctx) do
            c when is_binary(c) ->
              if not is_map_key(recv, "__own") and c in hidden(ctx, {:s, name}),
                do: quote(do: RT.hidden_call(env(), rb_self, unquote(r), unquote(name), unquote(aq), unquote(kw), unquote(bq))),
                else: class_call(c, name, aq, kw, bq, ctx)

            nil ->
              # (`self.x` reaches a private one)
              send_q(r, name, aq, kw, bq, if(recv["type"] == "self_node", do: %{ctx | hidden: %{}}, else: ctx))
          end

        call =
          if n["safe_navigation"],
            do: quote(do: if(unquote(r) == nil, do: nil, else: unquote(call))),
            else: call

        {block([quote(do: unquote(r) = unquote(rq)), with_break(call, tag)]), ctx}
    end
  end

  # --- builtin iterators as loops ------------------------------------------
  # `n.times`, `a.upto(b)`, `a.downto(b)`, `xs.each`, `xs.each_with_index` with a
  # literal block run synchronously and the block can't escape, so when the block
  # rebinds outer locals (`e = x`, `d[j] = e`) it is compiled as a loop that
  # threads them, exactly like `while`. Escaping blocks keep capturing values.
  @iter_arity %{"times" => 0, "upto" => 1, "downto" => 1, "each" => 0, "each_with_index" => 0, "each_char" => 0,
                "each_index" => 0, "reverse_each" => 0, "each_key" => 0, "each_value" => 0, "each_pair" => 0}

  @doc false
  # Shared with the interpreter: outer locals (of `outer`) a loop-compatible
  # iterator block rebinds, or nil if the block isn't loop-compatible.
  def iter_rebinds(%{"name" => name, "block" => %{"type" => "block_node"} = b} = n, outer) do
    with k when k != nil <- @iter_arity[name],
         true <- plain_args(n, k) and n["safe_navigation"] != true,
         ps = RuBEAM.Interpreter.params(b["parameters"]),
         true <- ps.opt == [] and (ps.kw == [] and ps.kwrest == nil) and ps.block == nil and Enum.all?(ps.req, &is_binary/1) do
      outer_set = MapSet.difference(assigned(b["body"]), MapSet.new(ps.req ++ List.wrap(ps.rest)))
      MapSet.intersection(outer_set, outer)
    else
      _ -> nil
    end
  end

  def iter_rebinds(_, _), do: nil

  defp iter_loop?(%{"name" => name, "block" => %{"type" => "block_node"} = b} = n, ctx) do
    with false <- ctx.noloop,
         k when k != nil <- @iter_arity[name],
         true <- plain_args(n, k) and n["safe_navigation"] != true,
         ps = RuBEAM.Interpreter.params(b["parameters"]),
         true <- ps.opt == [] and (ps.kw == [] and ps.kwrest == nil) and ps.block == nil and Enum.all?(ps.req, &is_binary/1) do
      outer = MapSet.difference(assigned(b["body"]), MapSet.new(ps.req ++ List.wrap(ps.rest)))
      threadable(MapSet.intersection(outer, MapSet.put(ctx.vars, "__self__")), ctx) != []
    else
      _ -> false
    end
  end

  defp iter_loop?(_, _), do: false

  defp c_iter(n, ctx) do
    name = n["name"]
    b = n["block"]
    ps = RuBEAM.Interpreter.params(b["parameters"])
    pnames = ps.req ++ List.wrap(ps.rest)
    names = threadable(MapSet.intersection(MapSet.difference(assigned(b["body"]), MapSet.new(pnames)), MapSet.put(ctx.vars, "__self__")), ctx)

    {rq, ctx} = c(n["receiver"], ctx)
    {aq, _, ctx} = c_args(n["arguments"], ctx)
    r = tmp()
    lim = tmp()
    tag = RuBEAM.Fresh.tag("loop")

    counter? = name in ["times", "upto", "downto"]
    ptypes = Map.new(pnames, &{&1, :any}) |> then(&if(counter? and ps.req != [], do: Map.put(&1, hd(ps.req), :int), else: &1))
    stmts = body_list(b["body"])
    btypes = Types.infer(stmts, Map.merge(Map.take(ctx.types, MapSet.to_list(ctx.vars)), ptypes), ctx.rets)

    lctx = %{
      ctx
      | loop: %{tag: tag, names: names},
        vars: MapSet.union(ctx.vars, MapSet.new(pnames)),
        types: Map.merge(ctx.types, btypes),
        vecs: MapSet.difference(ctx.vecs, MapSet.new(pnames)),
        rev: MapSet.difference(ctx.rev, MapSet.new(pnames))
    }

    # (append-only arrays: see c_while)
    {bq, rev} = c_iter_body(b, rev_names(%{"statements" => b["body"]}, names, ctx), lctx)

    vars = Enum.map(names, &v/1)
    tv = tup_vars(names)
    x = tmp()
    i = tmp()

    bind = fn args_q ->
      cond do
        pnames == [] -> []
        ps.rest != nil -> [quote(do: unquote(Enum.map(pnames, &v/1)) = RT.block_rest(unquote(args_q), unquote(length(ps.req))))]
        length(ps.req) == 1 -> [quote(do: unquote(v(hd(ps.req))) = hd(unquote(args_q)))]
        true -> [quote(do: unquote(Enum.map(ps.req, &v/1)) = RT.block_args(unquote(args_q), unquote(length(ps.req)), &env/0))]
      end
    end

    step = fn args_q ->
      body = block(bind.(args_q) ++ [bq])

      if flag?({:wnext, tag}) do
        quote do
          try do
            unquote(body)
            unquote(tv)
          catch
            :throw, {:rb_wnext, unquote(tag), vals} -> vals
          end
        end
      else
        block([body, tv])
      end
    end

    loop_q =
      if counter? do
        {start, cond_q, next_q} =
          case name do
            "times" -> {0, quote(do: unquote(i) < unquote(r)), quote(do: unquote(i) + 1)}
            "upto" -> {r, quote(do: unquote(i) <= unquote(lim)), quote(do: unquote(i) + 1)}
            "downto" -> {r, quote(do: unquote(i) >= unquote(lim)), quote(do: unquote(i) - 1)}
          end

        lv = tmp()

        quote do
          unquote(lv) = fn unquote_splicing([lv, i | vars]) ->
            if unquote(cond_q) do
              unquote(tv) = unquote(step.(quote(do: [unquote(i)])))
              unquote(lv).(unquote_splicing([lv, next_q | vars]))
            else
              unquote(tup([r | vars]))
            end
          end

          unquote(lv).(unquote_splicing([lv, start | vars]))
        end
      else
        {items, args_q} =
          case name do
            "each_with_index" -> {quote(do: Enum.with_index(RT.to_list(unquote(r)))), quote(do: [elem(unquote(x), 0), elem(unquote(x), 1)])}
            "each_char" -> {quote(do: RuBEAM.Str.chars(unquote(r))), quote(do: [unquote(x)])}
            "each_index" -> {quote(do: Enum.to_list(0..(length(RT.to_list(unquote(r))) - 1)//1)), quote(do: [unquote(x)])}
            "reverse_each" -> {quote(do: Enum.reverse(RT.to_list(unquote(r)))), quote(do: [unquote(x)])}
            "each_key" -> {quote(do: Enum.map(RT.to_list(unquote(r)), &hd/1)), quote(do: [unquote(x)])}
            "each_value" -> {quote(do: Enum.map(RT.to_list(unquote(r)), &List.last/1)), quote(do: [unquote(x)])}
            _ -> {quote(do: RT.to_list(unquote(r))), quote(do: [unquote(x)])}
          end

        quote do
          unquote(tv) = Enum.reduce(unquote(items), unquote(tv), fn unquote(x), unquote(tv) -> unquote(step.(args_q)) end)
          unquote(tup([r | vars]))
        end
      end

    loop_q =
      if flag?({:wbreak, tag}) do
        quote do
          try do
            unquote(loop_q)
          catch
            :throw, {:rb_wbreak, unquote(tag), val, unquote(tv)} -> unquote(tup([quote(do: val) | vars]))
          end
        end
      else
        loop_q
      end

    guard =
      case name do
        "times" -> quote(do: is_integer(unquote(r)))
        n2 when n2 in ["upto", "downto"] -> quote(do: is_integer(unquote(r)) and is_integer(unquote(lim)))
        "each_char" -> quote(do: is_binary(unquote(r)))
        n2 when n2 in ["each_key", "each_value", "each_pair"] -> quote(do: RT.hash?(unquote(r)))
        "each_index" -> quote(do: is_list(unquote(r)) or RT.vec?(unquote(r)))
        "reverse_each" -> quote(do: is_list(unquote(r)) or RT.vec?(unquote(r)) or RT.hash?(unquote(r)))
        _ -> quote(do: RT.iterable?(unquote(r)))
      end

    # Anything else (a user object's #each, a Float#upto, ...) takes the normal
    # block path, where rebinding a captured local raises ImmutableError.
    fallback_node = %{
      n
      | "receiver" => %{"type" => "__q__", "q" => r},
        "arguments" => if(n["arguments"], do: %{n["arguments"] | "arguments" => [%{"type" => "__q__", "q" => lim}]})
    }

    # (the call first: its block may rebind the variables returned next to its value)
    fctx = %{ctx | noloop: true, rev: MapSet.new()}
    held = held_receiver(n, ctx)
    # an `each` that changes its object: called on the variable that holds it, which gets the change
    {fb, _} = if held, do: c(Map.delete(%{fallback_node | "receiver" => n["receiver"]}, "__builtin_recv"), fctx), else: c_send(fallback_node, fctx)
    outs = vars ++ (List.wrap(held) -- names |> Enum.map(&v/1))
    t = tmp()
    fb = block([quote(do: unquote(t) = unquote(fb))])
    # (a block of its own sees an array that an outer loop builds as it is)
    turned = for x <- names, MapSet.member?(ctx.rev, x), do: rev_q(x)
    fb = block(turned ++ [fb] ++ turned)
    loop_q = if rev == [], do: loop_q, else: block(Enum.map(rev, &rev_q/1) ++ [quote(do: unquote(tup([t | vars])) = unquote(loop_q))] ++ Enum.map(rev, &rev_q/1) ++ [tup([t | vars])])
    loop_q = if outs == vars, do: loop_q, else: block([quote(do: unquote(tup([t | vars])) = unquote(loop_q)), tup([t | outs])])

    pre = [quote(do: unquote(r) = unquote(rq))] ++ if(aq != [], do: [quote(do: unquote(lim) = unquote(hd(aq)))], else: [])

    {block(pre ++ [
       quote do
         unquote(tup([t | outs])) =
           if unquote(guard), do: unquote(loop_q), else: unquote(block([fb, tup([t | outs])]))
       end,
       t
     ]), ctx}
  end

  # the variable that a loop's receiver is in, when a method of the loop's name may change it
  defp held_receiver(%{"name" => name, "receiver" => r}, ctx) when is_map_key(ctx.mut, name) do
    held =
      case r do
        %{"type" => "local_variable_read_node", "name" => l} -> if(MapSet.member?(ctx.vars, l), do: l)
        %{"type" => t} when t in ["instance_variable_read_node", "self_node"] and ctx.kind == :instance -> "__self__"
        _ -> nil
      end

    if held != nil and threadable(MapSet.new([held]), ctx) != [], do: held
  end

  defp held_receiver(_, _), do: nil

  # The body with the arrays that can be built in reverse; without them when a block in it was compiled as a function
  # after all, whose value could be the array.
  defp c_iter_body(b, [], ctx), do: {elem(c_seq(b["body"], ctx, :discard), 0), []}

  defp c_iter_body(b, rev, ctx) do
    before = Process.put(:rubeam_rev_blocks, 0)
    {q, _} = c_seq(b["body"], %{ctx | rev: MapSet.union(ctx.rev, MapSet.new(rev))}, :discard)
    if Process.put(:rubeam_rev_blocks, before) == 0, do: {q, rev}, else: c_iter_body(b, [], ctx)
  end

  # a reopened builtin (`class Hash; include M; end`) is still built by the core
  defp class_call(c, "new", aq, kw, bq, _ctx) when c in ~w(Hash Array String Object Range Proc Regexp),
    do: quote(do: RT.call(env(), {:class, unquote(c)}, "new", unquote(aq), unquote(kw), unquote(bq)))

  defp class_call(c, "new", aq, kw, bq, ctx) do
    init = Enum.find_value(chain(ctx, c), & &1.methods["initialize"])

    # a class that defines its own `new` (`def self.new(name) = self[name]`)
    case find_method(ctx, c, "new", :smethods) do
      {_, owner} -> target_call(owner.mod, sname("new"), owner.smethods["new"], [{:class, c}, aq, kw, bq])
      nil -> class_new(c, init, aq, kw, bq, ctx)
    end
  end

  defp class_call(c, name, aq, kw, bq, ctx) do
    case find_method(ctx, c, name, :smethods) do
      {_, owner} -> target_call(owner.mod, sname(name), owner.smethods[name], [{:class, c}, aq, kw, bq])
      nil -> quote(do: RT.call(env(), {:class, unquote(c)}, unquote(name), unquote(aq), unquote(kw), unquote(bq)))
    end
  end

  # the name's atom for RT.call/7, where the compiler knows the name: the runtime
  # then skips turning it into one (~30 ns a call)
  defp name_atom(name) when is_binary(name), do: String.to_atom(name)
  defp name_atom(_), do: nil

  defp class_new(c, init, aq, kw, bq, ctx) do
    if init && is_list(aq) && kw == nil && simple_def?(init) &&
         length(aq) == length(RuBEAM.Interpreter.params(init["parameters"]).req),
       do: dyn_call(ctx.classes[c].mod, :__newp__, aq ++ [bq]),
       else: dyn_call(ctx.classes[c].mod, :__new__, [aq, kw, bq])
  end

  # (a name no core class has a compiled method of needs no look for one: RT.call_plain)
  defp call_fun(ctx, name), do: if(MapSet.member?(ctx.ext_names, name), do: :call, else: :call_plain)

  # Zero-arg core methods inlined behind a type test; anything else (including
  # user classes, which can't reopen Integer) goes through generic dispatch.
  defp inline_core(name, r) do
    int = quote(do: is_integer(unquote(r)))
    num = quote(do: is_number(unquote(r)))
    list = quote(do: is_list(unquote(r)))
    str = quote(do: is_binary(unquote(r)))

    case name do
      "odd?" -> {quote(do: :erlang.band(unquote(r), 1) == 1), int}
      "even?" -> {quote(do: :erlang.band(unquote(r), 1) == 0), int}
      "zero?" -> {quote(do: unquote(r) == 0), num}
      "positive?" -> {quote(do: unquote(r) > 0), num}
      "negative?" -> {quote(do: unquote(r) < 0), num}
      "abs" -> {quote(do: abs(unquote(r))), num}
      "succ" -> {quote(do: unquote(r) + 1), int}
      "pred" -> {quote(do: unquote(r) - 1), int}
      "to_i" -> {r, int}
      "to_f" -> {quote(do: unquote(r) * 1.0), int}
      "to_s" -> {r, str}
      "size" -> {quote(do: length(unquote(r))), list}
      "length" -> {quote(do: length(unquote(r))), list}
      "empty?" -> {quote(do: unquote(r) == []), list}
      "first" -> {quote(do: List.first(unquote(r))), list}
      "nil?" -> {quote(do: unquote(r) == nil), true}
      _ -> nil
    end
  end

  # The head of a clause for objects of the classes cs: `%Obj{mod: c} when c in
  # [modules]`. A guard on class names compares the binaries one by one (about
  # 6 ns each, all of them on a miss: 250 ns for 40 classes); on module atoms it
  # is a jump table (3-4 ns whatever the length). A class without a module of
  # its own keeps the names. {pattern, guard}
  defp class_in(ctx, cs, extra \\ []) do
    mods = Enum.map(cs, &(ctx.classes[&1] && ctx.classes[&1].mod))
    var = Macro.var(:c, __MODULE__)

    {field, vals} =
      if mods != [] and Enum.all?(mods, &(is_atom(&1) and &1 != nil)),
        do: {:mod, mods |> Enum.uniq() |> Enum.sort()},
        else: {:class, Enum.sort(cs)}

    pat = {:%, [], [{:__aliases__, [alias: false], [:RuBEAM, :Obj]}, {:%{}, [], [{field, var} | extra]}]}
    {pat, quote(do: unquote(var) in unquote(vals))}
  end

  # `self.class`, `x.nil?`: a few program classes define these (proxies,
  # ActiveRecord::Promise), so each call site has a clause for them; any other
  # receiver gets Object's answer here instead of a dispatch through the
  # runtime (about 170 ns), unless a method of the name was defined at run
  # time. Classes below BasicObject only are left to the runtime: they send
  # these names to method_missing.
  defp core_fallback(ctx, "class", [], nil, nil) do
    basic = basic_only(ctx)
    quote(do: (%RuBEAM.Obj{class: c} = o when c not in unquote(basic) -> RT.obj_class(env(), o)))
  end

  defp core_fallback(ctx, "nil?", [], nil, nil) do
    basic = basic_only(ctx)

    quote do
      %RuBEAM.Obj{class: c} = o when c not in unquote(basic) -> RT.obj_nil?(env(), o)
      x when x == nil -> true
      x when is_binary(x) or is_number(x) or is_list(x) or is_boolean(x) -> false
      {k, _} when k in [:sym, :hash] -> false
      {:mhash, _, _} -> false
    end
  end

  defp core_fallback(_, _, _, _, _), do: []

  # the program's classes whose superclass chain ends at BasicObject, not Object
  defp basic_only(ctx) do
    key = {:rubeam_basic_only, ctx.main, map_size(ctx.classes)}

    # (kept by the process too, for code compiled while the program runs)
    with nil <- Process.get(key) do
      l = once_a_program(:basic_only, fn -> for {c, _} <- ctx.classes, below_basic_object?(ctx, c, 0), do: c end)
      Process.put(key, l)
      l
    end
  end

  defp below_basic_object?(_ctx, _c, 64), do: false
  defp below_basic_object?(_ctx, "BasicObject", _), do: true
  defp below_basic_object?(_ctx, "Object", _), do: false

  defp below_basic_object?(ctx, c, d) do
    case ctx.classes[c] do
      %{sup: sup} when is_binary(sup) -> below_basic_object?(ctx, sup, d + 1)
      _ -> false
    end
  end

  # `default_logger` from `def self.logger`, which subclasses override: self is
  # the class or one of its subclasses, each of whose methods is called
  # directly, as `Post.primary_key` is; a class made at run time
  # (`Class.new(Base)`) goes through `slow` (RT.call, about 300 ns)
  defp self_class_dispatch(ctx, name, aq, kw, bq, slow) do
    groups =
      subclasses(ctx, ctx.class)
      |> Enum.flat_map(fn c ->
        case find_method(ctx, c, name, :smethods) do
          {_, o} -> [{o.name, c}]
          _ -> []
        end
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    if map_size(groups) > 64 do
      slow.(aq, kw, bq)
    else
      {pre, aq, kw, bq} = once(aq, kw, bq)

      clauses =
        groups
        |> Enum.map(fn {o, cs} -> {o, listed(ctx, cs)} end)
        |> Enum.reject(&match?({_, []}, &1))
        |> Enum.flat_map(fn {o, cs} ->
          owner = ctx.classes[o]
          call = target_call(owner.mod, sname(name), owner.smethods[name], [self_var(), aq, kw, bq])
          quote(do: ({:class, c} when c in unquote(Enum.sort(cs)) -> unquote(call)))
        end)

      block(pre ++ [{:case, [], [self_var(), [do: clauses ++ quote(do: (_ -> unquote(slow.(aq, kw, bq))))]]}])
    end
  end

  # A call compiled as several branches (one for each kind of receiver) has its
  # arguments and block evaluated once, before them: {statements, args, kw, block}.
  # Written out in every branch, a block inside a block inside a block was
  # compiled 27 times.
  #
  # Plain variables are named too when anything else is: in `f(x, x = 5)` the
  # first argument is the old x.
  defp once(aq, kw, bq) do
    case literal_kw(kw) do
      [_ | _] = pairs when is_list(aq) ->
        # (literal keywords stay a list of pairs, each value named in order, so
        # target_call can still see the keys)
        {pre, aq2, vals, bq2} = once(aq ++ Enum.map(pairs, &elem(&1, 1)), nil, bq)
        _ = vals
        {args, vals} = Enum.split(aq2, length(aq))
        {pre, args, Enum.zip_with(pairs, vals, fn {k, _}, v -> {{:sym, k}, v} end), bq2}

      _ ->
        once_items(aq, kw, bq)
    end
  end

  # `f(a: 1, b: x)` as c_args builds it (`[] ++ [{{:sym, "a"}, 1}] ++ …`), or as
  # once leaves it: [{"a", value q}, …]; nil for anything else (a `**splat`)
  defp literal_kw({:++, _, [acc, [{{:sym, k}, vq}]]}) when is_binary(k) do
    case literal_kw(acc) do
      nil -> nil
      l -> l ++ [{k, vq}]
    end
  end

  defp literal_kw([]), do: []

  defp literal_kw(l) when is_list(l) do
    if Enum.all?(l, &match?({{:sym, k}, _} when is_binary(k), &1)), do: Enum.map(l, fn {{:sym, k}, v} -> {k, v} end)
  end

  defp literal_kw(_), do: nil

  defp once_items(aq, kw, bq) do
    items = if(is_list(aq), do: aq, else: [aq]) ++ [kw, bq]

    if Enum.all?(items, &(const_q?(&1) or var_q?(&1))) do
      {[], aq, kw, bq}
    else
      {items, pre} =
        Enum.map_reduce(items, [], fn q, pre ->
          if const_q?(q), do: {q, pre}, else: (t = tmp(); {t, [quote(do: unquote(t) = unquote(q)) | pre]})
        end)

      {args, [kw, bq]} = Enum.split(items, -2)
      {Enum.reverse(pre), if(is_list(aq), do: args, else: hd(args)), kw, bq}
    end
  end

  defp const_q?(q) when is_atom(q) or is_number(q) or is_binary(q) or q == [], do: true
  defp const_q?({k, x}) when k in [:sym, :symproc] and is_binary(x), do: true
  defp const_q?(_), do: false

  defp var_q?({name, _, c}) when is_atom(name) and is_atom(c), do: true
  defp var_q?(_), do: false

  # A receiver that is a class held in a variable (`klass = self.class;
  # klass.primary_key`): the class methods the program defines are called
  # directly, as `Post.primary_key` is (class_call), instead of being looked up
  # through the interpreter's method cache (about 100 ns a call).
  @max_class_static 64
  defp send_q(r, name, aq, kw, bq, ctx) do
    apart = hidden(ctx, {:s, name})

    case class_targets(ctx, name, false, apart) do
      [] ->
        send_q2(r, name, aq, kw, bq, ctx)

      groups ->
        {pre, aq, kw, bq} = once(aq, kw, bq)

        clauses =
          Enum.flat_map(groups, fn {owner, cs} ->
            call = target_call(owner.mod, sname(name), owner.smethods[name], [r, aq, kw, bq])
            quote(do: ({:class, c} when c in unquote(cs) -> unquote(call)))
          end)

        other = quote(do: (_ -> unquote(send_q2(r, name, aq, kw, bq, ctx))))
        block(pre ++ [{:case, [], [r, [do: clauses ++ other]]}])
    end
  end

  # [{owner info, classes whose `self.name` it defines}]; none for a name with
  # the mutating convention (its call sites aren't compiled here)
  # Names a core value answers (`[]`, `size`, `fetch`) are left alone: later
  # passes (core_read, core_blank) rewrite their calls by matching them as
  # emitted, and the receiver of most of them isn't a class.
  @value_classes ~w(Array Hash String Integer Float Symbol Range NilClass Proc Regexp)
  defp class_targets(ctx, name, mut_ok, apart \\ []) do
    targets =
      if (not mut_ok and Map.has_key?(RuBEAM.Mutation.get(), name)) or
           Enum.any?(@value_classes, &RuBEAM.MethodTables.responds?(&1, name)),
        do: [],
        else: for({_, c} = t <- smethod_owners(ctx, name), c not in apart, ctx.own == nil or not MapSet.member?(ctx.own, c), do: t)

    if length(targets) <= @max_class_static do
      targets
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {o, cs} -> {ctx.classes[o], Enum.sort(cs)} end)
    else
      []
    end
  end

  defp smethod_owners(ctx, name) do
    once_a_program({:smethods, name}, fn ->
      for {c, _} <- ctx.classes, {:method, owner} <- [find_method(ctx, c, name, :smethods)], do: {owner.name, c}
    end)
  end

  defp send_q2(r, name, aq, kw, bq, ctx) do
    apart = hidden(ctx, name)

    cond do
      apart == [] and not is_map_key(ctx.hidden, {:s, name}) ->
        send_q3(r, name, aq, kw, bq, ctx, [], [])

      true ->
        {pre, aq, kw, bq} = once(aq, kw, bq)
        block(pre ++ [send_q3(r, name, aq, kw, bq, ctx, apart, hidden_clauses(ctx, name, aq, kw, bq))])
    end
  end

  # `apart`: the classes `turned` (hidden_clauses) turns away
  defp send_q3(r, name, aq, kw, bq, ctx, apart, turned) do
    # (core_fallback answers these for the classes not listed)
    ctx = if name in ["class", "nil?"], do: %{ctx | own: nil}, else: ctx

    cond do
      MapSet.member?(ctx.user_names, name) ->
        inline =
          case {aq, kw, bq, listed(ctx, attr_classes(ctx, name) -- apart)} do
            {[], nil, nil, [_ | _] = cs} ->
              {pat, guard} = class_in(ctx, cs, ivars: quote(do: iv))

              quote do
                unquote(pat) when unquote(guard) -> unquote(ivar_read(quote(do: iv), String.to_atom("@" <> name)))
              end

            _ ->
              []
          end

        via =
          cond do
            name in @core_names -> :obj_core_call
            MapSet.member?(ctx.ext_names, name) -> :obj_call
            true -> :obj_value_call
          end

        generic = fn aq, kw, bq -> quote(do: RT.unquote(via)(unquote(r), unquote(fname(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq), env())) end
        static = static_clauses(ctx, name, :all, [r, aq, kw, bq], apart)

        cond do
          static != nil ->
            {pre, aq, kw, bq} = once(aq, kw, bq)
            static = static_clauses(ctx, name, :all, [r, aq, kw, bq], apart)
            # (the clauses are every compiled class with a method of this name,
            # attr_readers included, but not attr_writers)
            # (the name's atom and whether a core class has an extension of it are
            # known here: a String receiver skips both lookups)
            other =
              if String.ends_with?(name, "=") do
                quote(do: (_ -> RT.call(env(), unquote(r), unquote(name), unquote(aq), unquote(kw), unquote(bq))))
              else
                rest = if MapSet.member?(ctx.ext_names, name), do: :static_rest, else: :static_rest_plain
                quote(do: (_ -> RT.unquote(rest)(env(), unquote(r), unquote(String.to_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq))))
              end
            block(pre ++ [{:case, [], [r, [do: inline ++ static ++ turned ++ core_fallback(ctx, name, aq, kw, bq) ++ unlisted_clauses(ctx, name, aq, kw, bq) ++ other]]}])

          inline != [] or turned != [] ->
            rest = if apart != [] or turned != [], do: unlisted_clauses(ctx, name, aq, kw, bq), else: []
            {:case, [], [r, [do: inline ++ turned ++ rest ++ quote(do: (_ -> unquote(generic.(aq, kw, bq))))]]}

          true ->
            generic.(aq, kw, bq)
        end

      turned != [] ->
        {:case, [], [r, [do: turned ++ unlisted_clauses(ctx, name, aq, kw, bq) ++ quote(do: (_ -> unquote(send_q3(r, name, aq, kw, bq, ctx, [], []))))]]}

      name == "class" and aq == [] and kw == nil and bq == nil ->
        other = quote(do: (_ -> RT.unquote(call_fun(ctx, name))(env(), unquote(r), :class, "class", [], nil, nil)))
        {:case, [], [r, [do: core_fallback(ctx, name, aq, kw, bq) ++ other]]}

      aq == [] and kw == nil and bq == nil and inline_core(name, r) != nil ->
        case inline_core(name, r) do
          {fast, true} ->
            fast

          {fast, guard} ->
            quote do
              if unquote(guard),
                do: unquote(fast),
                else: RT.unquote(call_fun(ctx, name))(env(), unquote(r), unquote(String.to_atom(name)), unquote(name), [], nil, nil)
            end
        end

      name == "call" and kw == nil and bq == nil ->
        # (named first: `k.call(i += 1)` assigns outside the branches)
        {pre, aq, _, _} = once(aq, nil, nil)

        quote do
          unquote_splicing(pre)
          case unquote(r) do
            f when is_function(f, 1) -> f.(unquote(aq))
            %RuBEAM.Proc{body: {:compiled, f}} -> f.(unquote(aq))
            _ -> RT.unquote(call_fun(ctx, "call"))(env(), unquote(r), :call, "call", unquote(aq), nil, nil)
          end
        end

      # builtin-only method: on a String/Array it skips the generic dispatch layers
      kw == nil and not Map.has_key?(@no_direct, name) ->
        if MapSet.member?(ctx.other_names, name),
          do: quote(do: RT.core_call_any(unquote(r), unquote(name), unquote(aq), unquote(bq), env())),
          else: quote(do: RT.core_call(unquote(r), unquote(String.to_atom(name)), unquote(name), unquote(aq), unquote(bq), env()))

      true ->
        quote(do: RT.unquote(call_fun(ctx, name))(env(), unquote(r), unquote(String.to_atom(name)), unquote(name), unquote(aq), unquote(kw), unquote(bq)))
    end
  end

  # `x << y`, `h[k] = v`, `o.a = 1`, `s.upcase!` — copy-on-write + rebind the receiver variable
  defp c_mutating(n, ctx) do
    cond do
      # a compiled class method on a class named by a constant: a class is no
      # value to store back, so it's an ordinary call (as `St[k]` is), without
      # the two lookups RT.mutating makes
      c = static_smethod(n["receiver"], n["name"], ctx) ->
        {aq, kw, ctx} = c_args(n["arguments"], ctx)
        {bq, tag, ctx} = c_block_arg(n["block"], ctx)
        {with_break(class_value_call(c, n["name"], aq, kw, bq, ctx), tag), ctx}

      vec_mut?(n, ctx) -> c_vec_mut(n, ctx, :value)
      rev_append?(n, ctx.rev) -> c_rev_append(n, ctx)
      true -> c_mutating_cow(n, ctx)
    end
  end

  # Inside a loop that owns an append-only accumulator: prepend (see c_while).
  # Strings etc. keep the normal path, so the list test happens at runtime.
  defp c_rev_append(n, ctx) do
    var = v(n["receiver"]["name"])
    {[aq], _, ctx} = c_args(n["arguments"], ctx)
    {ret, new, kind, arg} = {tmp(), tmp(), tmp(), tmp()}

    # the argument is evaluated first, outside the branch: it may rebind variables
    {quote do
       unquote(arg) = unquote(aq)

       unquote(var) =
         if is_list(unquote(var)) do
           [unquote(arg) | unquote(var)]
         else
           {unquote(ret), unquote(new), unquote(kind)} = RT.mutating(env(), unquote(var), unquote(n["name"]), [unquote(arg)], nil, nil)
           _ = {unquote(ret), unquote(kind)}
           unquote(new)
         end
     end, ctx}
  end

  defp c_mutating_cow(n, ctx), do: hold_receiver(n, ctx, false, &c_mutating_cow_held/2)

  defp c_mutating_cow_held(%{"name" => s} = n, ctx) when s in ["send", "public_send", "__send__"] do
    args = (n["arguments"] || %{})["arguments"] || []
    # arguments the target method may update, rebound after the call
    rebound =
      for {a, i} <- Enum.with_index(Enum.drop(args, 1)),
          match?(%{"type" => "local_variable_read_node"}, a) and not MapSet.member?(ctx.captured, a["name"]) or
            (match?(%{"type" => "self_node"}, a) and (ctx.init? or ctx.mut?) and ctx.kind == :instance),
          do: {a, i}

    if rebound == [] or Enum.any?(args, &(&1["type"] in ["splat_node", "block_argument_node"])) do
      c_mutating_cow_plain(n, ctx)
    else
      {rq, ctx} = c(n["receiver"], ctx)
      {aq, kw, ctx} = c_args(n["arguments"], ctx)
      {bq, tag, ctx} = c_block_arg(n["block"], ctx)
      {ret, new, kind, outs} = {tmp(), tmp(), tmp(), tmp()}
      # (where a class has a `send` of its own, the object may be one of its)
      call =
        if MapSet.member?(ctx.user_names, s),
          do: quote(do: RT.own_send_inout(env(), unquote(rq), unquote(s), unquote(aq), unquote(kw), unquote(bq))),
          else: quote(do: RT.send_inout(env(), unquote(rq), unquote(aq), unquote(kw), unquote(bq)))

      call = with_break(call, tag)
      head = quote(do: {unquote(ret), unquote(new), unquote(kind), unquote(outs)} = unquote(call))
      {upd, ctx} = rebind_receiver(n["receiver"], n["name"], quote(do: {nil, unquote(new), unquote(kind)}), n, ctx)

      backs =
        for {a, i} <- rebound do
          case a do
            %{"type" => "self_node"} -> quote(do: rb_self = Enum.at(unquote(outs), unquote(i)))
            %{"name" => l} -> quote(do: unquote(v(l)) = unquote(revec(l, quote(do: Enum.at(unquote(outs), unquote(i))), ctx)))
          end
        end

      {block([head, upd] ++ backs ++ [quote(do: _ = unquote(outs)), ret]), ctx}
    end
  end

  defp c_mutating_cow_held(n, ctx), do: c_mutating_cow_plain(n, ctx)

  defp c_mutating_cow_plain(n, ctx) do
    {rq, ctx} = c(n["receiver"], ctx)
    {aq, kw, ctx} = c_args(n["arguments"], ctx)
    {bq, tag, ctx} = c_block_arg(n["block"], ctx)
    {pre, aq, kw, bq} = args_first(n, %{inout: []}, aq, kw, bq, ctx)
    apart = if n["receiver"]["type"] == "self_node", do: [], else: hidden(ctx, n["name"])

    {pre, rq, aq, kw, bq, blk_pre} =
      if apart == [] do
        {pre, rq, aq, kw, bq, []}
      else
        {o, {pre2, aq, kw, _}, {blk_pre, [], nil, bq}} = {tmp(), once(aq, kw, nil), once([], nil, bq)}
        {pre ++ [quote(do: unquote(o) = unquote(rq)) | pre2], o, aq, kw, bq, blk_pre}
      end

    # (`list.delete_if { break }`: Ruby keeps what was deleted by then)
    {pre, rq} = if tag != nil and flag?({:break, tag}) and not var_q?(rq), do: (o = tmp(); {pre ++ [quote(do: unquote(o) = unquote(rq))], o}), else: {pre, rq}
    broke = fn val -> quote(do: RT.broke_off(unquote(rq), unquote(n["name"]), unquote(val))) end

    mut =
      case {aq, kw, bq, listed(ctx, accessor_classes(ctx, n["name"]) -- apart)} do
        # `o.y = v` where `y=` is an attr_accessor's: the ivar written here,
        # as RT.mutating does once it has looked the method up (~150 ns)
        {[vq], nil, nil, [_ | _] = cs} ->
          {o, val} = {tmp(), tmp()}
          iv = n["name"] |> String.trim_trailing("=") |> then(&String.to_atom("@" <> &1))

          {pat, guard} = class_in(ctx, cs)

          quote do
            case unquote(rq) do
              unquote(pat) = unquote(o) when unquote(guard) ->
                unquote(val) = unquote(vq)
                {unquote(val), RuBEAM.Holder.put(unquote(o), unquote(iv), unquote(val)), :mutated}

              unquote(o) ->
                RT.mutating(env(), unquote(o), unquote(n["name"]), unquote(aq), nil, nil)
            end
          end

        _ ->
          # (where a class has a `send` of its own, the object may be one of its)
          to = if n["name"] in ["send", "public_send", "__send__"] and MapSet.member?(ctx.user_names, n["name"]), do: :own_send, else: :mutating
          q = quote(do: RT.unquote(to)(env(), unquote(rq), unquote(n["name"]), unquote(aq), unquote(kw), unquote(bq)))
          if apart == [], do: with_break(q, tag, broke), else: q
      end

    mut =
      if apart == [] do
        mut
      else
        turned = fn q -> quote(do: {unquote(setter_value(n["name"], aq, q)), unquote(rq), :same}) end
        with_break(block(blk_pre ++ [guard_hidden(rq, mut, ctx, n["name"], aq, kw, bq, turned)]), tag, broke)
      end

    ret = tmp()
    {upd, ctx} = rebind_receiver(n["receiver"], n["name"], mut, n, ctx, ret)
    {block(pre ++ [upd, ret]), ctx}
  end

  # `response << BodyProxy.new(response.pop)`: an argument that changes the
  # receiver's variable is evaluated first, so the call gets the receiver as
  # the argument left it (Ruby's receiver is the object, changed in place)
  # So is one that may change an ivar the call may change too (see ivar_moves?),
  # `@env[k] = work_out(k)`, `x.add(@env, work_out)`: the ivar is read after it
  defp args_first(n, m, aq, kw, bq, ctx) do
    args = n["arguments"]

    first? =
      case n["receiver"] do
        %{"type" => "local_variable_read_node", "name" => l} -> MapSet.member?(assigned(args), l)
        r -> ivar_moves?(r, ctx) and calls?(args)
      end or (Enum.any?(m.inout, &ivar_moves?(RuBEAM.Mutation.arg_at(n, &1), ctx)) and calls?(args))

    if first? do
      # (the block stays in the call: a block that breaks is compiled inside
      # the call's break box)
      {pre, aq, kw, nil} = once(aq, kw, nil)
      {pre, aq, kw, bq}
    else
      {[], aq, kw, bq}
    end
  end

  # A holder (RuBEAM.Holder) changes in place and a call hands back the same
  # handle: nothing to store back, which skips reading and comparing its state.
  defp holder_q(q), do: quote(do: match?(%RuBEAM.Obj{ivars: %{__holder__: _}}, unquote(q)))

  # `upd` stores `new` into an ivar of self (rebinding rb_self), unless the
  # call handed back what the ivar holds (`cur`, read again: the same term, a
  # pointer compare): most calls on a name that mutates somewhere don't change
  # their receiver (`@broadcasts.any? { … }`), and a put on a holder self is a
  # process dictionary write, on a value self a new map
  defp unless_holder(new, cur, upd) do
    if RuBEAM.Holder.mode() do
      quote do
        rb_self =
          case unquote(new) do
            %RuBEAM.Obj{ivars: %{__holder__: _}} -> rb_self
            n -> if(n === unquote(cur), do: rb_self, else: (unquote(upd); rb_self))
          end
      end
    else
      quote(do: rb_self = if(unquote(new) === unquote(cur), do: rb_self, else: (unquote(upd); rb_self)))
    end
  end

  # write_through's answer for a holder, without the call
  defp holder_or(new, outer_q, call) do
    if RuBEAM.Holder.mode(),
      do: quote(do: if(unquote(holder_q(new)), do: {nil, unquote(outer_q), :same}, else: unquote(call))),
      else: call
  end

  defp rebind_receiver(recv, name, mut, n, ctx, ret \\ Macro.var(:_, nil))

  # (`@x[k] ||= v`, as `@x[k] || (@x[k] = v)`; not `@x[a][b] ||= v`, which changes a hash in @x's)
  defp rebind_receiver(%{"type" => "call_node", "name" => "[]"} = recv, name, mut, %{"__memo_in" => true} = n, ctx, ret),
    do: rebind_receiver(recv, name, mut, Map.delete(n, "__memo_in"), ctx, ret)

  defp rebind_receiver(recv, name, mut, %{"__memo_in" => true} = n, ctx, ret),
    do: memo(fn -> rebind_receiver(recv, name, mut, Map.delete(n, "__memo_in"), ctx, ret) end, :memo_in)

  defp rebind_receiver(recv, name, mut, n, ctx, ret) do
    new = tmp()
    kind = tmp()
    head = quote(do: {unquote(ret), unquote(new), unquote(kind)} = unquote(mut))

    case recv do
      %{"type" => "local_variable_read_node", "name" => var} ->
        if MapSet.member?(ctx.captured, var) do
          {block([head, quote(do: if(unquote(kind) == :mutated, do: RT.captured_error(unquote(var))))]), ctx}
        else
          new = if MapSet.member?(ctx.vecs, var), do: quote(do: RT.to_vec(unquote(new))), else: new
          {block([head, quote(do: unquote(v(var)) = unquote(new))]), ctx}
        end

      %{"type" => "instance_variable_read_node", "name" => iv} ->
        cond do
          # an escaping block holds a copy of self (as set_ivar): a holder keeps
          # the change, anything else would lose it
          ctx.kind == :instance and ctx.in_block and not ctx.self_boxed and not Map.get(ctx, :self_block, false) ->
            {block([head, quote(do: if(unquote(kind) == :mutated, do: unquote(ivar_put_or(iv, new, quote(do: RT.block_ivar_error(unquote(iv)))))))]), ctx}

          # (self may be a class: as in set_ivar)
          ctx.kind == :instance and of_classes_too?(ctx) ->
            set = quote(do: if(unquote(kind) == :mutated, do: RT.set_civar(unquote(ctx.main), rb_self, unquote(String.to_atom(iv)), unquote(new))))

            if ctx.init? or ctx.mut? do
              own = quote(do: if(unquote(kind) == :same, do: rb_self, else: unquote(ivar_put(String.to_atom(iv), new))))
              {block([head, quote(do: rb_self = if(is_struct(rb_self, RuBEAM.Obj), do: unquote(own), else: (unquote(set); rb_self)))]), ctx}
            else
              own = quote(do: if(unquote(kind) == :mutated, do: unquote(ivar_put_or(iv, new, quote(do: RT.ivar_error(unquote(iv)))))))
              {block([head, quote(do: if(is_struct(rb_self, RuBEAM.Obj), do: unquote(own), else: unquote(set)))]), ctx}
            end

          (ctx.init? or ctx.mut?) and ctx.kind == :instance ->
            put = ivar_put(String.to_atom(iv), new)
            {block([head, quote(do: rb_self = if(unquote(kind) == :same, do: rb_self, else: unquote(put)))]), ctx}

          # class-level state (`@hooks[name] << x` in a class method)
          ctx.kind != :instance ->
            {block([head, quote(do: if(unquote(kind) == :mutated, do: RT.set_civar(unquote(ctx.main), rb_self, unquote(String.to_atom(iv)), unquote(new))))]), ctx}

          true ->
            {block([head, quote(do: if(unquote(kind) == :mutated, do: unquote(ivar_put_or(iv, new, quote(do: RT.ivar_error(unquote(iv)))))))]), ctx}
        end

      r when r == nil or (is_map(r) and :erlang.map_get("type", r) == "self_node") ->
        if (ctx.init? or ctx.mut?) and ctx.kind == :instance,
          do: {block([head, quote(do: rb_self = unquote(new))]), ctx},
          else: {block([head, quote(do: _ = {unquote(new), unquote(kind)})]), ctx}

      %{"type" => "global_variable_read_node", "name" => g} when g in ["$LOAD_PATH", "$:", "$-I"] ->
        {block([head, quote(do: if(unquote(kind) == :mutated, do: :persistent_term.put(:rubeam_load_path, unquote(new))))]), ctx}

      # a literal receiver (`{a: 1}.merge!(h)`): nothing else can see it, so the
      # mutation is just its result
      %{"type" => t} when t in ~w(hash_node array_node string_node interpolated_string_node) ->
        {block([head, quote(do: _ = {unquote(new), unquote(kind)})]), ctx}

      # `ActiveSupport.event_reporter.subscribe(s)`: a class's state went back
      # through its writer (RT.write_through), and the class is unchanged; a
      # constant holding an object gets the changed object, as `LIST << x` does
      %{"type" => t} = r when t in ["constant_read_node", "constant_path_node"] ->
        {cq, ctx} = c(r, ctx)

        back =
          case cq do
            # ENV: the process's environment, changed in place (`ENV["X"] ||= y`)
            {{:., _, [_, :os_env]}, _, []} -> quote(do: RT.os_env_write(unquote(new)))
            {{:., _, [_, :argv]}, _, []} -> quote(do: RT.argv_write(unquote(new)))
            {{:., _, [_, :const_get]}, _, [main, full]} when is_binary(full) -> quote(do: RT.const_write_back(unquote(main), unquote(full), unquote(new)))
            _ -> quote(do: RT.const_changed_error(unquote(name)))
          end

        {block([head, quote(do: if(unquote(kind) == :mutated, do: unquote(back)))]), ctx}

      # `Thread.current[:evs] << e` (lowered to Thread.__tl_get): the changed
      # value goes back under its key
      %{"type" => "call_node", "name" => "__tl_get", "receiver" => %{"type" => "constant_read_node", "name" => "Thread"},
        "arguments" => %{"arguments" => [key]}} ->
        if RuBEAM.Mutation.plain_key?(key) do
          {kq, ctx} = c(key, ctx)
          {block([head, quote(do: if(unquote(kind) == :mutated, do: RuBEAM.Native.Server.pput(unquote(kq), unquote(new))))]), ctx}
        else
          temp_error(head, kind, name, n, ctx)
        end

      # `h.keys.sort!`: a value the call just made; nothing else holds it
      r ->
        cond do
          RuBEAM.Mutation.fresh_value?(r) ->
          {block([head, quote(do: _ = {unquote(new), unquote(kind)})]), ctx}

          through_reader?(r) ->
            {oq, ctx} = c(r["receiver"] || %{"type" => "self_node", "line" => r["line"]}, ctx)
            outer = back_call(r, oq, quote(do: unquote(new)), kind, name)
            {upd, ctx} = rebind_receiver(r["receiver"], r["name"] <> "=", outer, n, ctx)
            {block([head, upd]), ctx}

          # `_validators[k] << v`: the element goes back with []=, then the
          # collection back through its reader
          index_through_reader?(r) ->
            [key] = r["arguments"]["arguments"]
            {cq, ctx} = c(r["receiver"], ctx)
            {kq, ctx} = c(key, ctx)
            outer = quote(do: RT.write_index(env(), unquote(cq), unquote(kq), unquote(new), unquote(kind)))
            {upd, ctx} = rebind_receiver(r["receiver"], "[]=", outer, n, ctx)
            {block([head, upd]), ctx}

          true ->
            temp_error(head, kind, name, n, ctx)
        end
    end
  end

  defp index_through_reader?(%{"type" => "call_node", "name" => "[]", "block" => nil, "receiver" => %{"type" => "call_node"} = rr,
                               "arguments" => %{"arguments" => [key]}}),
       do: RuBEAM.Mutation.plain_key?(key) and (through_reader?(rr) or index_through_reader?(rr)) and not RuBEAM.Mutation.fresh_value?(rr)

  defp index_through_reader?(%{"type" => "call_node", "name" => "[]", "block" => nil, "receiver" => %{"type" => t}, "arguments" => %{"arguments" => [key]}})
       when t in ["local_variable_read_node", "instance_variable_read_node", "constant_read_node", "constant_path_node"],
       do: RuBEAM.Mutation.plain_key?(key)

  defp index_through_reader?(_), do: false

  defp memo_readers(classes) do
    # (a class's own readers, `def self.auth_classes = @classes ||= {}`: only the ivar)
    own =
      for {c, k} <- classes, {m, %{"type" => "def_node", "parameters" => nil, "body" => body}} <- k.smethods,
          %{"name" => iv} <- [memo_body(body)], iv != "@" <> m, into: %{}, do: {{{:class, c}, m}, String.to_atom(iv)}

    # (one with a writer of its own may take parameters: `delegate :headers` is `def headers(...)`)
    for {c, k} <- classes, {m, %{"type" => "def_node", "parameters" => ps, "body" => body}} <- k.methods,
        ps == nil or is_map_key(k.methods, "__back_" <> m <> "="),
        back = reader_kind(m, body, k.methods), back != nil, into: own, do: {{c, m}, back}
  end

  # where a changed value goes back: the memoized ivar, a hidden writer of one
  # element (see RuBEAM.Lower.back_writer), or nowhere, for a method that
  # only shares its name with an ivar (`def cache = @cache.first`)
  defp reader_kind(m, body, methods) do
    writer = "__back_" <> m <> "="

    case memo_body(body) do
      %{"name" => iv} -> String.to_atom(iv)
      nil ->
        cond do
          is_map_key(methods, writer) -> {:writer, writer}
          mentions_ivar?(body, "@" <> m) and not returns_ivar?(body, "@" <> m) -> :computed
          mentions_ivar?(body, "@" <> m) and not only_ivar?(body, "@" <> m) -> :either
          true -> nil
        end
    end
  end

  defp mentions_ivar?(%{"name" => iv}, iv), do: true
  defp mentions_ivar?(%{} = n, iv), do: Enum.any?(Map.values(n), &mentions_ivar?(&1, iv))
  defp mentions_ivar?(l, iv) when is_list(l), do: Enum.any?(l, &mentions_ivar?(&1, iv))
  defp mentions_ivar?(_, _), do: false

  # is it always the ivar's (`@x`, or `@x = …`), with nothing returned earlier
  defp only_ivar?(%{"type" => "instance_variable_" <> _, "name" => iv}, iv), do: true
  defp only_ivar?(%{"type" => "statements_node", "body" => [_ | _] = b}, iv), do: only_ivar?(List.last(b), iv) and not returns?(b)
  defp only_ivar?(_, _), do: false

  defp returns?(%{"type" => "return_node"}), do: true
  defp returns?(%{} = n), do: Enum.any?(Map.values(n), &returns?/1)
  defp returns?(l) when is_list(l), do: Enum.any?(l, &returns?/1)
  defp returns?(_), do: false

  # can the method's value be the ivar's: its last expression, or a `return`
  defp returns_ivar?(body, iv), do: tail_ivar?(body, iv) or return_ivar?(body, iv)

  defp tail_ivar?(%{"type" => "instance_variable_" <> _, "name" => iv}, iv), do: true
  defp tail_ivar?(%{"type" => "statements_node", "body" => b}, iv) when is_list(b) and b != [], do: tail_ivar?(List.last(b), iv)
  defp tail_ivar?(%{"type" => t} = n, iv) when t in ["or_node", "and_node"], do: tail_ivar?(n["left"], iv) or tail_ivar?(n["right"], iv)
  # a call's value isn't its receiver (a block may well return it: `synchronize { @x }`)
  defp tail_ivar?(%{"type" => "call_node", "block" => b, "name" => n, "receiver" => r}, iv),
    do: tail_ivar?(b, iv) or (n in ["tap", "freeze", "itself"] and tail_ivar?(r, iv))
  defp tail_ivar?(%{"type" => t}, _) when t in ["def_node", "class_node", "module_node"], do: false
  defp tail_ivar?(%{"type" => _} = n, iv), do: n |> Map.drop(["predicate", "ensure_clause"]) |> Map.values() |> Enum.any?(&tail_ivar?(&1, iv))
  defp tail_ivar?(l, iv) when is_list(l), do: Enum.any?(l, &tail_ivar?(&1, iv))
  defp tail_ivar?(_, _), do: false

  defp return_ivar?(%{"type" => "return_node"} = n, iv), do: tail_ivar?(n["arguments"], iv)
  defp return_ivar?(%{} = n, iv), do: Enum.any?(Map.values(n), &return_ivar?(&1, iv))
  defp return_ivar?(l, iv) when is_list(l), do: Enum.any?(l, &return_ivar?(&1, iv))
  defp return_ivar?(_, _), do: false

  @doc """
  Can a changed value go back through the reader def `d` named `m`
  (RT.write_through)? Not when it's computed: no ivar of its name in it, not
  memoized, no hidden writer (`back?`: the class has `__back_m=`). Then
  `to_a.any?` in a Set's method doesn't change the Set, whatever `any?` does.
  """
  def reader_writes_back?(m, %{"body" => body}, back?),
    do: back? or memo_body(body) != nil or mentions_ivar?(body, "@" <> m)

  defp memo_body(%{"type" => "statements_node", "body" => [st]}), do: memo_body(st)
  defp memo_body(%{"type" => "parentheses_node", "body" => b}), do: memo_body(b)
  # (also `def request = @_request`, a reader under another name)
  defp memo_body(%{"type" => t} = w) when t in ["instance_variable_or_write_node", "instance_variable_read_node"], do: w
  defp memo_body(_), do: nil

  # `x.r.add(e)`, `x` rebindable: the changed value goes back through the
  # reader (its writer, or the attribute / memoized ivar behind it), then x
  # is rebound — Swift's get/modify/set
  defp through_reader?(%{"type" => "call_node"} = c), do: RuBEAM.Mutation.reader_root(c) not in [nil]
  defp through_reader?(_), do: false

  # (`lines << x`, without a receiver, is never a core value's: Mutation.fresh_value?)
  defp back_call(%{"receiver" => recv, "name" => r}, oq, new, kind, name) do
    if recv != nil and RuBEAM.Mutation.fresh_name?(r),
      do: quote(do: RT.write_held(env(), unquote(oq), unquote(r), unquote(new), unquote(kind))),
      else: quote(do: RT.write_through(env(), unquote(oq), unquote(r), unquote(new), unquote(kind), unquote(name)))
  end

  defp temp_error(head, kind, name, _n, ctx),
    do: {block([head, quote(do: if(unquote(kind) == :mutated, do: RT.temp_mutation_error(unquote(name))))]), ctx}

  defp c_index_write(n, ctx, op) do
    if vec_local?(n["receiver"], ctx) and not MapSet.member?(ctx.captured, n["receiver"]["name"]) and plain_args(n, 1),
      do: c_vec_index_write(n, ctx, op),
      else: c_index_write_cow(n, ctx, op)
  end

  defp c_vec_index_write(n, ctx, op) do
    var = v(n["receiver"]["name"])
    {[iq], _, ctx} = c_args(n["arguments"], ctx)
    {rhs, ctx} = c(n["value"], ctx)
    {idx, cur, val} = {tmp(), tmp(), tmp()}

    value =
      case op do
        :or -> quote(do: unquote(cur) || unquote(rhs))
        o -> elem(c_binop(o, %{"type" => "__q__", "q" => cur}, %{"type" => "__q__", "q" => rhs}, ctx), 0)
      end

    {block([
       quote(do: unquote(idx) = unquote(iq)),
       quote(do: unquote(cur) = unquote(vget_q(var, idx))),
       quote(do: unquote(val) = unquote(value)),
       quote(do: {_, unquote(var)} = unquote(vset_q(var, idx, val))),
       val
     ]), ctx}
  end

  # a class's own method, for its value: a name that may mutate has an entry
  # returning {value, receiver, inout args} (see c_mut_call); a class is no value
  # to store back, and RT.mutating dropped what it changed in arguments too
  defp class_value_call(c, name, aq, kw, bq, ctx) do
    q = class_call(c, name, aq, kw, bq, ctx)
    if Map.has_key?(ctx.mut, name), do: quote(do: elem(unquote(q), 0)), else: q
  end

  defp static_smethod(recv, name, ctx) do
    with c when is_binary(c) <- class_receiver(recv, ctx),
         {_, _} <- find_method(ctx, c, name, :smethods),
         do: c,
         else: (_ -> nil)
  end

  # `St[k] ||= v`, St a class with compiled [] and []=: direct calls
  defp c_index_write_cow(n, ctx, op) when op == :or or is_binary(op) do
    c = n["block"] == nil and static_smethod(n["receiver"], "[]", ctx) && static_smethod(n["receiver"], "[]=", ctx)

    if c do
      {aq, _, ctx} = c_args(n["arguments"], ctx)
      {rhs, ctx} = c(n["value"], ctx)
      {cur, val} = {tmp(), tmp()}

      # (each index evaluated once; a literal list keeps the positional entry)
      {binds, idx, idx_set} =
        if is_list(aq) do
          ts = Enum.map(aq, fn _ -> tmp() end)
          {Enum.zip_with(ts, aq, fn t, a -> quote(do: unquote(t) = unquote(a)) end), ts, ts ++ [val]}
        else
          t = tmp()
          {[quote(do: unquote(t) = unquote(aq))], t, quote(do: unquote(t) ++ [unquote(val)])}
        end

      value =
        case op do
          :or -> quote(do: unquote(cur) || unquote(rhs))
          o -> quote(do: RT.op(env(), unquote(o), unquote(cur), unquote(rhs)))
        end

      set = class_value_call(c, "[]=", idx_set, nil, nil, ctx)

      {block(binds ++ [
         quote(do: unquote(cur) = unquote(class_value_call(c, "[]", idx, nil, nil, ctx))),
         quote(do: unquote(val) = unquote(value)),
         # (`x[k] ||= v` doesn't write a value that's there)
         if(op == :or, do: quote(do: if(unquote(cur), do: nil, else: unquote(set))), else: set),
         val
       ]), ctx}
    else
      c_index_write_cow2(n, ctx, op)
    end
  end

  defp c_index_write_cow(n, ctx, op), do: c_index_write_cow2(n, ctx, op)

  defp c_index_write_cow2(n, ctx, op), do: hold_receiver(n, ctx, true, &c_index_write_cow3(&1, &2, op))

  defp c_index_write_cow3(n, ctx, op) do
    {r, ctx} = c(n["receiver"], ctx)
    {aq, _, ctx} = c_args(n["arguments"], ctx)
    {rhs, ctx} = c(n["value"], ctx)
    cur = tmp()
    val = tmp()
    idx = tmp()

    value =
      case op do
        :or -> quote(do: unquote(cur) || unquote(rhs))
        o -> quote(do: RT.op(env(), unquote(o), unquote(cur), unquote(rhs)))
      end

    mut = quote(do: RT.mutating(env(), unquote(r), "[]=", unquote(idx) ++ [unquote(val)], nil, nil))
    rebind = fn -> rebind_receiver(n["receiver"], "[]=", mut, n, ctx) end
    {upd, ctx} = if op == :or, do: memo(rebind, :memo_in), else: rebind.()

    {block([
       quote(do: unquote(idx) = unquote(aq)),
       quote(do: unquote(cur) = RT.call(env(), unquote(r), :"[]", "[]", unquote(idx), nil, nil)),
       quote(do: unquote(val) = unquote(value)),
       upd,
       val
     ]), ctx}
  end

  # "Hash"/"Array"/"String" when the class extends one of them
  defp value_self_builtin?(ctx, name) do
    with true <- ctx.kind == :instance and ctx.class != nil and Map.get(ctx, :self_block) != true,
         false <- RuBEAM.Builtins.mutator?(name),
         base when base != nil <- value_base(ctx, ctx.class),
         true <- RuBEAM.MethodTables.responds?(base, name) do
      Enum.all?(subclasses(ctx, ctx.class), &(find_method(ctx, &1, name) == nil and find_method(ctx, &1, "method_missing") == nil))
    else
      _ -> false
    end
  end

  defp value_base(ctx, name) do
    Enum.find_value(Stream.iterate(name, &(ctx.classes[&1] && ctx.classes[&1].sup)) |> Enum.take(50), fn
      c when c in ["Hash", "Array", "String"] -> c
      _ -> nil
    end)
  end

  defp forwarding_super(n, ctx) do
    {bq, tag, ctx} = c_block_arg(n["block"], ctx)
    {q, ctx} = c_super(quote(do: rb_args), quote(do: rb_kw), bq || blk_var(), n, ctx)
    {with_break(q, tag), ctx}
  end

  defp own_def(ctx) do
    case ctx.classes[ctx.class] do
      %{methods: %{} = ms, smethods: %{} = ss} ->
        own = if ctx.kind == :class, do: ss[ctx.method], else: ms[ctx.method]
        if is_map(own), do: own

      _ -> nil
    end
  end

  # every parameter a variable super can pass on (not `*`, `**`, `...` nor a destructured one)
  defp all_named?(ps) do
    Enum.all?((ps["requireds"] || []) ++ (ps["optionals"] || []) ++ (ps["keywords"] || []), &is_binary(&1["name"])) and
      (ps["rest"] == nil or is_binary(ps["rest"]["name"])) and
      (ps["keyword_rest"] == nil or match?(%{"type" => "keyword_rest_parameter_node", "name" => n} when is_binary(n), ps["keyword_rest"]))
  end

  defp rebinds_params?(own, ps) do
    names = for %{"name" => n} <- (ps["requireds"] || []) ++ (ps["optionals"] || []) ++ (ps["keywords"] || []) ++ List.wrap(ps["rest"]) ++ List.wrap(ps["keyword_rest"]), is_binary(n), do: n
    not MapSet.disjoint?(assigned(own["body"]), MapSet.new(names))
  end

  # arguments super changed, rebound to the variables passed
  # (`some?`: outs may be nil, when nothing was changed)
  defp super_outs(n, name, outs, ctx, some? \\ false) do
    for {pos, k} <- Enum.with_index((ctx.mut[name] || %{inout: []}).inout),
        %{"type" => "local_variable_read_node", "name" => l} <- [RuBEAM.Mutation.arg_at(n, pos)],
        not MapSet.member?(ctx.captured, l) do
      got = quote(do: RT.unvec(Enum.at(unquote(outs), unquote(k))))

      if some?,
        do: quote(do: unquote(v(l)) = if(unquote(outs) == nil, do: unquote(v(l)), else: unquote(revec(l, got, ctx)))),
        else: quote(do: unquote(v(l)) = unquote(revec(l, got, ctx)))
    end
  end

  defp c_super(aq, kw, bq, n, ctx) do
    info = ctx.classes[ctx.class] || unsupported(n, "super outside a class (in #{inspect(ctx.class)})")
    # an alias forwarding to the inherited method of another name
    name = n["__super_name"] || ctx.method
    # (by the name called, which needn't be this method's: one kept as `__super_x`)
    mut_conv? = is_map_key(ctx.mut, name)

    cond do
      ctx.init? or (name == "initialize" and ctx.kind == :instance) ->
        case Enum.find(chain(ctx, info.sup), &Map.has_key?(&1.methods, "initialize")) do
          nil ->
            {quote(do: rb_self = RT.super_default_init(env(), rb_self, unquote(info.sup), unquote(aq), unquote(kw), unquote(bq))), ctx}

          owner ->
            {quote(do: rb_self = unquote(owner.mod).rb_initialize(rb_self, unquote(aq), unquote(kw), unquote(bq))), ctx}
        end
        |> then(fn {q, ctx} -> {block([q, nil]), ctx} end)

      ctx.kind == :class ->
        case find_method(ctx, info.sup, name, :smethods) do
          # a mutating-convention method returns {value, self, outs}: the value,
          # and the arguments it changed (`def self.valid(o) = super + [:b]`)
          {_, owner} when mut_conv? ->
            {r, outs} = {tmp(), tmp()}
            call = dyn_call(owner.mod, sname(name), [self_var(), aq, kw, bq])
            {block([quote(do: {unquote(r), _, unquote(outs)} = unquote(call)), quote(do: _ = unquote(outs))] ++ super_outs(n, name, outs, ctx) ++ [r]), ctx}

          {_, owner} -> {dyn_call(owner.mod, sname(name), [self_var(), aq, kw, bq]), ctx}
          # `def self.new(...) = super.deduplicate`: allocate and initialize
          nil when name == "new" ->
            {quote(do: RuBEAM.Interpreter.construct(elem(rb_self, 1), unquote(aq), unquote(kw), unquote(bq), env())), ctx}

          nil when mut_conv? ->
            {r, outs} = {tmp(), tmp()}
            call = quote(do: RT.class_super_mut(env(), rb_self, unquote(name), unquote(aq), unquote(kw), unquote(bq)))
            {block([quote(do: {unquote(r), unquote(outs)} = unquote(call)), quote(do: _ = unquote(outs))] ++ super_outs(n, name, outs, ctx, true) ++ [r]), ctx}

          # into Class/Module's own method (`def self.===(o) = super || …`)
          nil -> {quote(do: RT.class_super(env(), rb_self, unquote(name), unquote(aq), unquote(kw), unquote(bq))), ctx}
        end

      true ->
        case find_method(ctx, info.sup, name) do
          {_, owner} when mut_conv? ->
            {r, s2, outs} = {tmp(), tmp(), tmp()}
            call = dyn_call(owner.mod, fname(name), [self_var(), aq, kw, bq])
            upd = if ctx.mut?, do: quote(do: rb_self = unquote(s2)), else: quote(do: _ = unquote(s2))
            {block([quote(do: {unquote(r), unquote(s2), unquote(outs)} = unquote(call)), upd, quote(do: _ = unquote(outs))] ++ super_outs(n, name, outs, ctx) ++ [r]), ctx}

          {_, owner} -> {dyn_call(owner.mod, fname(name), [self_var(), aq, kw, bq]), ctx}

          # the end of a copying method's chain: Object's initialize_dup runs initialize_copy
          nil when name in ["initialize_copy", "initialize_dup", "initialize_clone"] ->
            upd = if ctx.mut?, do: quote(do: rb_self = RT.copy_super(env(), rb_self, unquote(name), unquote(aq))), else: quote(do: _ = unquote(aq))
            {block([upd, quote(do: rb_self)]), ctx}

          # into the builtin class of `class X < Hash`: may mutate the value
          nil when mut_conv? ->
            if value_base(ctx, info.name) do
              {r, s2} = {tmp(), tmp()}
              upd = if ctx.mut?, do: quote(do: rb_self = unquote(s2)), else: quote(do: _ = unquote(s2))

              {block([
                 quote(do: {unquote(r), unquote(s2)} = RT.value_super(env(), rb_self, unquote(name), unquote(aq), unquote(kw), unquote(bq))),
                 upd,
                 r
               ]), ctx}
            else
              # (a method defined at run time above this one, as in a module
              # included at run time: Rails' generated attribute methods)
              {r, s2} = {tmp(), tmp()}
              upd = if ctx.mut?, do: quote(do: rb_self = unquote(s2)), else: quote(do: _ = unquote(s2))

              {block([
                 quote(do: {unquote(r), unquote(s2)} = RT.super_dyn_mut(env(), rb_self, unquote(info.name), unquote(name), unquote(aq), unquote(kw), unquote(bq))),
                 upd,
                 r
               ]), ctx}
            end

          nil -> {quote(do: RT.super_dyn(env(), rb_self, unquote(info.name), unquote(name), unquote(aq), unquote(kw), unquote(bq))), ctx}
        end
    end
  end
end
