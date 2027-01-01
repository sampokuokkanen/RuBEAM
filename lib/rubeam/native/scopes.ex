defmodule RuBEAM.Native.Scopes do
  @moduledoc """
  The blocks of Active Record's scopes, for a relation to run on itself (shims/patches/active_record/scoping/named.after.rb).

  `keep/4` takes a scope's block as it's defined. `body/3` gives the one that a model's `name` is, which the method cache
  finds: a method defined since, in the model or a class between, isn't the scope's.
  """
  alias RuBEAM.{Interpreter, MethodCache, Runtime, Values}

  def keep(env, {:class, c}, {:sym, name}, body) do
    main = env.program.main

    case Runtime.dyn_table(main, Runtime.singleton_key(c)) do
      %{^name => entry} -> :persistent_term.put({:rubeam_scope, main, c, name}, {entry, body})
      _ -> nil
    end

    nil
  end

  def body(env, {:class, c}, {:sym, name}) do
    case MethodCache.method(env.program, {:scope, c, name}, name, fn -> owner(env.program, c, name) end) do
      {:scope_of, k} -> elem(:persistent_term.get({:rubeam_scope, env.program.main, k, name}), 1)
      _ -> nil
    end
  end

  defp owner(%{main: main} = program, c, name) do
    k = Enum.find(Values.ancestors(c, program), &(:persistent_term.get({:rubeam_scope, main, &1, name}, nil) != nil))

    with true <- k != nil,
         {entry, body} when body != false <- :persistent_term.get({:rubeam_scope, main, k, name}),
         :public <- Interpreter.visibility({:class, c}, name, program),
         {:dynamic, ^entry} <- MethodCache.plain(Interpreter.user_method({:class, c}, name, program, false)) do
      {:scope_of, k}
    else
      _ -> false
    end
  end
end
