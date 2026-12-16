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

    ctx =
      case :persistent_term.get({:corundum_ctx, main}, nil) do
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

    if defs != [] do
      mut = Corundum.Mutation.analyze_more(defs, ctx.mut)
      prev = Corundum.Mutation.get()
      Corundum.Mutation.put(mut)
      mod = Module.concat(main, "Eval#{System.unique_integer([:positive])}")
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
                Code.compile_quoted(quoted, file)
                :ok
              rescue
                e -> {:error, e}
              end
            end)

          with {:error, e} <- res do
            errs = for d <- diags, d.severity == :error, do: d.message
            raise CompileError, description: "module_eval: internal compiler error: #{Exception.message(e)} #{Enum.join(errs, "; ")}"
          end
        after
          Code.compiler_options(opts)
        end
      after
        Corundum.Mutation.put(prev)
      end

      for d <- defs do
        name = d["name"]

        if d["receiver"],
          do: Runtime.put_dyn(main, Runtime.singleton_key(owner), name, {:fn, mod, String.to_atom("rs_" <> name), Map.has_key?(mut, name)}),
          else: Runtime.put_dyn(main, owner, name, {:fn, mod, String.to_atom("rb_" <> name), Map.has_key?(mut, name)})
      end
    end

    nil
  end

  defp body_list(%{"body" => b}) when is_list(b), do: b
  defp body_list(_), do: []

  # `module_eval(src, __FILE__, __LINE__ + 1)`: the source's lines start there
  defp relined(ast, 1), do: ast
  defp relined(%{} = n, off), do: Map.new(n, fn {"line", l} when is_integer(l) -> {"line", l + off - 1}; {k, v} -> {k, relined(v, off)} end)
  defp relined(l, off) when is_list(l), do: Enum.map(l, &relined(&1, off))
  defp relined(x, _), do: x
end
