defmodule Corundum.CoreChanged do
  @moduledoc """
  Whether a program changed a core class at run time (Runtime.core_changed?):
  read on every call on a core value, and almost never true (Rails' boot
  changes none). A function answering a constant costs a few ns, where a
  persistent term costs 24, so the answer is this module's code: when a core
  class first changes, Mains is made again with that program in its list.
  """

  defmodule Mains do
    @moduledoc false
    # (false, as a comparison: the type checker would take a literal false to
    # mean the callers' other branches are dead)
    def changed?(main), do: main == :none
  end

  def changed?(main), do: Mains.changed?(main)

  @doc "from now on, `main` has changed a core class"
  def mark(main) do
    mains = [main | :persistent_term.get({__MODULE__, :mains}, [])]
    :persistent_term.put({__MODULE__, :mains}, mains)
    m = {:var, 1, :M}
    member = {:call, 1, {:remote, 1, {:atom, 1, :lists}, {:atom, 1, :member}}, [m, :erl_parse.abstract(mains)]}

    forms = [
      {:attribute, 1, :module, Mains},
      {:attribute, 1, :export, [changed?: 1]},
      {:function, 1, :changed?, 1, [{:clause, 1, [m], [], [member]}]}
    ]

    {:ok, mod, bin} = :compile.forms(forms, [:binary])
    # (nothing stays in a function this short: the old code is dropped at once)
    :code.soft_purge(mod)
    {:module, _} = :code.load_binary(mod, ~c"corundum_core_changed", bin)
    :ok
  end
end
