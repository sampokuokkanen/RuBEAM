defmodule RuBEAM.Eval do
  @moduledoc """
  `module_eval` / `class_eval` of source text while the program boots.

  Rails generates many methods from strings at boot (ActiveSupport's
  CodeGenerator: attribute accessors, delegators; ActionView: templates). The
  program's compiler is in the VM, so the source is compiled like any other
  method — against the program's compile context (its classes and the
  mutation table) — into a fresh BEAM module, and the methods are registered
  in the owner's dynamic table (Runtime.put_dyn). Only method definitions are
  accepted: boot code defines methods, it doesn't run arbitrary statements.
  """
  alias RuBEAM.{Compiler, Runtime, RubyError}

  @compiler_options [infer_signatures: false, debug_info: false, docs: false, no_warn_undefined: :all, ignore_module_conflict: true]
  @accessors ~w(attr_reader attr_writer attr_accessor)
  @visibilities ~w(private protected public)
  @hints ~w(silence_redefinition_of_method private public protected ruby2_keywords module_function)

  def module_eval(env, owner, src, file \\ "(eval)", line \\ 1) do
    main = env.program.main
    ekey = RuBEAM.Cache.eval_key(owner, src, file, line)

    # compiled at an earlier boot (see RuBEAM.Cache): its module is loaded
    case RuBEAM.Cache.eval_hit(main, ekey) do
      %{entries: entries} -> install(main, owner, entries)

      # one process compiles it: others that need it now wait for that module
      nil ->
        RuBEAM.Native.Lock.with_lock({:eval, ekey}, fn ->
          case RuBEAM.Cache.eval_hit(main, ekey) do
            %{entries: entries} -> install(main, owner, entries)
            nil -> compile_eval(env, owner, src, file, line, ekey)
          end
        end)
    end
  end

  @doc """
  `obj.instance_eval("source", file, line)`: {value, the object after it}. The
  source is a private method of the object's class, compiled (and kept by the
  cache) as module_eval's are.
  """
  def instance_eval(env, %RuBEAM.Obj{class: c} = obj, src, file, line) do
    name = "__evald_" <> (:crypto.hash(:sha256, [src, 0, file, 0, to_string(line)]) |> Base.encode16(case: :lower) |> binary_part(0, 16))
    code = "private def #{name}; #{src}\nend"

    if RuBEAM.Cache.eval_hit(env.program.main, RuBEAM.Cache.eval_key(c, code, file, line)) == nil, do: no_defs!(src, file)
    module_eval(env, c, code, file, line)
    {:dynamic_in, _, e} = Runtime.dyn_method(env.program, c, name)
    {v, new, _} = Runtime.mutating_dyn(env, obj, e, [], nil, nil)
    {v, new}
  end

  # (they would be every such object's, not this one's)
  @doc "Is this source text only methods (`def`s)?"
  def definitions?(src, file) do
    body = body_list(RuBEAM.Parser.parse_string!(src, file)["statements"])
    body != [] and Enum.all?(body, &(&1["type"] == "def_node"))
  end

  defp no_defs!(src, file) do
    for %{"type" => "def_node", "name" => n} <- body_list(RuBEAM.Parser.parse_string!(src, file)["statements"]),
        do: RubyError.raise!("NotImplementedError", "instance_eval of source text that defines a method (#{n}) isn't supported by RuBEAM: define it in the object's class")
  end

  defp compile_eval(env, owner, src, file, line, ekey) do
    if System.get_env("RUBEAM_DEBUG_EVAL"),
      do: IO.puts(:stderr, "[eval] #{inspect(owner)} #{file}:#{line} in #{inspect(self())} #{inspect(binary_part(src, 0, min(byte_size(src), 160)))}")

    RuBEAM.Cache.with_ctx(env.program.main, fn
      nil -> RubyError.raise!("NotImplementedError", "module_eval of source text: no compile context")
      ctx -> compile_with(ctx, env.program.main, owner, src, file, line, ekey)
    end)
    |> tap(fn _ -> RuBEAM.Timing.parts("texts compiled as the program ran") end)
  end

  defp compile_with(ctx, main, owner, src, file, line, ekey) do
    ast =
      RuBEAM.Timing.part("parse and lower", fn ->
        src
        |> RuBEAM.Parser.parse_string!(file)
        |> relined(line)
        |> RuBEAM.Desugar.run()
        |> RuBEAM.Lower.run()
        |> own_cvars(if Map.has_key?(ctx.classes, owner), do: owner, else: "Object")
      end)

    {defs, vis, other} = ast["statements"] |> body_list() |> declarations()
    # (the last of two of a name)
    defs = defs |> Enum.reverse() |> Enum.uniq_by(&{&1["receiver"] != nil, &1["name"]}) |> Enum.reverse()

    if other != [],
      do: RubyError.raise!("NotImplementedError", "module_eval: only method definitions are supported (#{hd(other)["type"]} #{hd(other)["name"]})")

    # (nothing to compile: remembered too, or each boot would find that out again)
    if defs == [], do: RuBEAM.Cache.eval_compiled(main, ekey, [], [])

    if defs != [] do
      {compiled, bangs} = RuBEAM.Timing.part("names", fn -> RuBEAM.Cache.ctx_names(main, ctx) end)
      RuBEAM.Mutation.put_defined_bangs(for %{"name" => n} = d <- defs, String.ends_with?(n, "!") or (RuBEAM.Mutation.fresh_name?(n) and RuBEAM.Compiler.held_ivar(d) != :none), into: bangs, do: n)
      # A name already defined (compiled, or eval'd before) keeps its calling
      # convention: its methods return what that convention says, so code
      # eval'd here calling them must expect it, and a method eval'd under the
      # name answers in it too (a delegate `def where_clause(...) =
      # scope.where_clause(...)` calls a memoizing `scope`, which would make it
      # mutating, where Relation's where_clause isn't)
      dyn = :persistent_term.get({:rubeam_dyn_names, main}, %{})
      # (one eval'd before as changing self is known as that: the same text for
      # a second class, define_callbacks' `_run_validate_callbacks!`, lost what
      # its callbacks changed)
      known? = &(MapSet.member?(compiled, &1) or Map.get(dyn, &1) == false)

      mut =
        for {n, m} <- RuBEAM.Timing.part("mutation", fn -> RuBEAM.Mutation.analyze_more(defs, ctx.mut) end), not known?.(n) or is_map_key(ctx.mut, n),
            into: %{}, do: {n, Map.get(ctx.mut, n, m)}

      prev = RuBEAM.Mutation.get()
      RuBEAM.Mutation.put(mut)
      # named by what it compiles: stable across boots (see RuBEAM.Cache)
      mod = Module.concat(main, "Eval" <> (ekey |> Base.encode16(case: :lower) |> binary_part(0, 16)))
      owner_class = if Map.has_key?(ctx.classes, owner), do: owner

      try do
        quoted =
          RuBEAM.Timing.part("to Elixir", fn ->
            Compiler.pd_inline(Compiler.compile_fragment(Map.put(%{ctx | mut: mut}, :late, MapSet.new(Map.keys(mut) -- Map.keys(ctx.mut))), owner_class, mod, defs))
          end)

        unit = RuBEAM.Timing.part("cache key", fn -> RuBEAM.Cache.unit(quoted, file, @compiler_options) end)
        Process.put({__MODULE__, :unit}, unit)
        opts = Code.compiler_options()
        Code.compiler_options(@compiler_options)

        try do
          # generated code: warnings (unused temporaries) aren't the program's
          {res, diags} =
            Code.with_diagnostics(fn ->
              try do
                case RuBEAM.Cache.eval_unit(main, unit) do
                  nil ->
                    {:beams, RuBEAM.Timing.part("Elixir and Erlang", fn -> Compiler.compile_one(quoted, file) end)}

                  beams ->
                    RuBEAM.Timing.part("load", fn -> RuBEAM.Cache.load_beams(beams) end)
                    {:beams, beams}
                end
              rescue
                e -> {:error, e}
              end
            end)

          case res do
            {:error, e} ->
              errs = for d <- diags, d.severity == :error, do: d.message
              raise CompileError, description: "module_eval: internal compiler error: #{Exception.message(e)} #{Enum.join(errs, "; ")}"

            {:beams, beams} ->
              Process.put({__MODULE__, :beams}, beams)
          end
        after
          Code.compiler_options(opts)
        end
      after
        RuBEAM.Mutation.put(prev)
      end

      # with the owner left out (an anonymous module's name differs from boot to
      # boot): what the cache keeps
      entries =
        for d <- defs do
          name = d["name"]

          if d["receiver"],
            do: {:singleton, name, {:fn, mod, String.to_atom("rs_" <> name), Map.has_key?(mut, name)}},
            else: {:owner, name, {:fn, mod, String.to_atom("rb_" <> name), Map.has_key?(mut, name)}}
        end

      finish(main, owner, ekey, Process.delete({__MODULE__, :beams}) || [], entries ++ vis, Process.delete({__MODULE__, :unit}))
    else
      finish(main, owner, ekey, [], vis)
    end
  end

  # (Lower took the source for a program's, whose @@x are Object's)
  defp own_cvars(ast, "Object"), do: ast
  defp own_cvars(%{"type" => t, "owner" => "Object"} = n, owner) when t in ["__cvar_get", "__cvar_set"], do: own_cvars(%{n | "owner" => owner}, owner)
  defp own_cvars(%{} = n, owner), do: Map.new(n, fn {k, v} -> {k, if(is_map(v) or is_list(v), do: own_cvars(v, owner), else: v)} end)
  defp own_cvars(l, owner) when is_list(l), do: Enum.map(l, &own_cvars(&1, owner))
  defp own_cvars(x, _), do: x

  defp finish(main, owner, ekey, beams, entries, unit \\ nil) do
    RuBEAM.Timing.part("install", fn -> install(main, owner, entries) end)
    RuBEAM.Timing.part("keep", fn -> RuBEAM.Cache.eval_compiled(main, ekey, beams, entries, unit) end)
    nil
  end

  # the methods, then how visible they are
  defp install(main, owner, entries) do
    for [{k, _, _} | _] = group <- Enum.chunk_by(entries, &elem(&1, 0)) do
      if k == :visibility,
        do: for({_, name, e} <- group, do: Runtime.put_dyn_visibility(main, owner, name, if(e in [:private, :protected], do: e))),
        else: Runtime.put_dyns(main, entry_owner(k, owner), for({_, name, e} <- group, do: {name, e}))
    end

    nil
  end

  # The text's defs, the visibility it gives them ({:visibility, name, :private |
  # :protected | :public}), and the statements that are neither. `private` alone is for the defs after it,
  # `private def x` and `private :x` for those they name. CRuby's hints
  # (`ruby2_keywords def x`) leave just the def.
  defp declarations(stmts) do
    {defs, vis, other, _} =
      Enum.reduce(stmts, {[], [], [], :public}, fn
        %{"type" => "nil_node"}, acc ->
          acc

        %{"type" => "call_node", "receiver" => nil, "name" => n, "arguments" => nil}, {defs, vis, other, now} when n in @hints ->
          {defs, vis, other, if(n in @visibilities, do: visibility(n), else: now)}

        %{"type" => "call_node", "receiver" => nil, "name" => n, "arguments" => %{"arguments" => args}}, {defs, vis, other, now} when n in @hints ->
          {ds, vs, os} = declarations(args)
          given = if n in @visibilities, do: visibility(n), else: now
          names = for({:visibility, m, _} <- vs, do: m) ++ for(%{"type" => t, "unescaped" => m} when t in ["symbol_node", "string_node"] <- os, do: m)
          names = if n in @visibilities, do: names, else: for({:visibility, m, _} <- vs, do: m)
          os = Enum.reject(os, &(&1["type"] in ["symbol_node", "string_node"]))
          {defs ++ ds, vis ++ for(m <- names, do: {:visibility, m, given}), other ++ os, now}

        # `ruby2_keywords :x if respond_to?(:ruby2_keywords, true)`: as without the check
        %{"type" => "if_node", "subsequent" => nil, "statements" => %{"body" => body},
          "predicate" => %{"type" => "call_node", "receiver" => nil, "name" => "respond_to?", "arguments" => %{"arguments" => [%{"unescaped" => n} | _]}}} = st,
        {defs, vis, other, now} when n in @hints ->
          case declarations(body) do
            {[], [], []} -> {defs, vis, other, now}
            _ -> {defs, vis, other ++ [st], now}
          end

        %{"type" => "call_node", "receiver" => nil, "name" => a, "arguments" => %{"arguments" => names}} = st, {defs, vis, other, now} when a in @accessors ->
          if Enum.all?(names, &(&1["type"] in ["symbol_node", "string_node"])) do
            ds = Enum.flat_map(names, &accessors(a, &1["unescaped"], st["line"]))
            {defs ++ ds, vis ++ for(d <- ds, do: {:visibility, d["name"], now}), other, now}
          else
            {defs, vis, other ++ [st], now}
          end

        %{"type" => "def_node", "receiver" => nil} = d, {defs, vis, other, now} ->
          {defs ++ [d], vis ++ [{:visibility, d["name"], now}], other, now}

        %{"type" => "def_node", "receiver" => %{"type" => "self_node"}} = d, {defs, vis, other, now} ->
          {defs ++ [d], vis, other, now}

        st, {defs, vis, other, now} ->
          {defs, vis, other ++ [st], now}
      end)

    {defs, vis, other}
  end

  # `attr_accessor :x` as the methods it makes
  defp accessors(a, x, line) do
    reader = if a != "attr_writer", do: "def #{x}\n@#{x}\nend\n", else: ""
    writer = if a != "attr_reader", do: "def #{x}=(value)\n@#{x} = value\nend\n", else: ""
    (reader <> writer) |> RuBEAM.Parser.parse_string!("(attr)") |> at_line(line) |> then(&body_list(&1["statements"]))
  end

  defp at_line(%{} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, at_line(v, l)} end)
  defp at_line(list, l) when is_list(list), do: Enum.map(list, &at_line(&1, l))
  defp at_line(x, _), do: x

  defp visibility(n), do: String.to_existing_atom(n)

  defp entry_owner(:owner, owner), do: owner
  defp entry_owner(:singleton, owner), do: Runtime.singleton_key(owner)

  defp body_list(%{"body" => b}) when is_list(b), do: b
  defp body_list(_), do: []

  # `module_eval(src, __FILE__, __LINE__ + 1)`: the source's lines start there
  defp relined(ast, 1), do: ast
  defp relined(%{} = n, off), do: Map.new(n, fn {"line", l} when is_integer(l) -> {"line", l + off - 1}; {k, v} -> {k, relined(v, off)} end)
  defp relined(l, off) when is_list(l), do: Enum.map(l, &relined(&1, off))
  defp relined(x, _), do: x
end
