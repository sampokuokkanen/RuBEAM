defmodule Corundum.Eval do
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
  alias Corundum.{Compiler, Runtime, RubyError}

  @hints ~w(silence_redefinition_of_method private public protected ruby2_keywords module_function)

  def module_eval(env, owner, src, file \\ "(eval)", line \\ 1) do
    main = env.program.main
    ekey = Corundum.Cache.eval_key(owner, src, file, line)

    # compiled at an earlier boot (see Corundum.Cache): its module is loaded
    case Corundum.Cache.eval_hit(main, ekey) do
      %{entries: entries} -> (for {k, name, e} <- entries, do: Runtime.put_dyn(main, entry_owner(k, owner), name, e)); nil
      nil -> compile_eval(env, owner, src, file, line, ekey)
    end
  end

  defp compile_eval(env, owner, src, file, line, ekey) do
    main = env.program.main

    ctx =
      case Corundum.Cache.ctx(main) do
        nil -> RubyError.raise!("NotImplementedError", "module_eval of source text: no compile context")
        ctx -> ctx
      end

    ast =
      src
      |> Corundum.Parser.parse_string!(file)
      |> relined(line)
      |> Corundum.Desugar.run()
      |> Corundum.Lower.run()

    stmts =
      ast["statements"]
      |> body_list()
      |> Enum.reject(fn
        %{"type" => "nil_node"} -> true
        # visibility and CRuby redefinition hints: no effect here
        %{"type" => "call_node", "receiver" => nil, "name" => n} when n in @hints -> true
        _ -> false
      end)

    {defs, other} = Enum.split_with(stmts, &match?(%{"type" => "def_node", "receiver" => r} when r == nil or :erlang.map_get("type", r) == "self_node", &1))

    if other != [],
      do: RubyError.raise!("NotImplementedError", "module_eval: only method definitions are supported (#{hd(other)["type"]} #{hd(other)["name"]})")

    # (nothing to compile: remembered too, or each boot would find that out again)
    if defs == [], do: Corundum.Cache.eval_compiled(main, ekey, [], [])

    if defs != [] do
      Corundum.Mutation.put_defined(Compiler.defined_names(ctx.classes, %{}) ++ Enum.map(defs, & &1["name"]))
      # A name already defined (compiled, or eval'd before) keeps its calling
      # convention: its methods return what that convention says, so code
      # eval'd here calling them must expect it, and a method eval'd under the
      # name answers in it too (a delegate `def where_clause(...) =
      # scope.where_clause(...)` calls a memoizing `scope`, which would make it
      # mutating, where Relation's where_clause isn't)
      compiled = MapSet.new(Compiler.defined_names(ctx.classes, %{}))
      dyn = :persistent_term.get({:corundum_dyn_names, main}, %{})
      known? = &(MapSet.member?(compiled, &1) or is_map_key(dyn, &1))

      mut =
        for {n, m} <- Corundum.Mutation.analyze_more(defs, ctx.mut), not known?.(n) or is_map_key(ctx.mut, n),
            into: %{}, do: {n, Map.get(ctx.mut, n, m)}

      prev = Corundum.Mutation.get()
      Corundum.Mutation.put(mut)
      # named by what it compiles: stable across boots (see Corundum.Cache)
      mod = Module.concat(main, "Eval" <> (ekey |> Base.encode16(case: :lower) |> binary_part(0, 16)))
      owner_class = if Map.has_key?(ctx.classes, owner), do: owner

      try do
        quoted = Compiler.compile_fragment(%{ctx | mut: mut}, owner_class, mod, defs)
        opts = Code.compiler_options()
        Code.compiler_options(infer_signatures: false, debug_info: false, docs: false, no_warn_undefined: :all, ignore_module_conflict: true)

        try do
          # generated code: warnings (unused temporaries) aren't the program's
          {res, diags} =
            Code.with_diagnostics(fn ->
              try do
                {:beams, Corundum.Compiler.compile_one(Corundum.Compiler.pd_inline(quoted), file)}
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
        Corundum.Mutation.put(prev)
      end

      entries =
        for d <- defs do
          name = d["name"]

          if d["receiver"],
            do: {Runtime.singleton_key(owner), name, {:fn, mod, String.to_atom("rs_" <> name), Map.has_key?(mut, name)}},
            else: {owner, name, {:fn, mod, String.to_atom("rb_" <> name), Map.has_key?(mut, name)}}
        end

      for {k, name, e} <- entries, do: Runtime.put_dyn(main, k, name, e)

      # cached with the owner left out (an anonymous module's name differs
      # from boot to boot)
      portable = for {k, name, e} <- entries, do: {if(k == owner, do: :owner, else: :singleton), name, e}
      Corundum.Cache.eval_compiled(main, ekey, Process.delete({__MODULE__, :beams}) || [], portable)
    end

    nil
  end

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
