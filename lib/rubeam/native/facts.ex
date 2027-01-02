defmodule RuBEAM.Native.Facts do
  @moduledoc """
  What a class's settings come to, kept until a setting changes.

  A query reads about twenty of its model's class-level settings (the primary
  key, the inheritance column, strict loading, the pool's name, role and shard),
  each a lookup or a walk up the superclasses, and they are the same each time once a
  program has booted. The patches that ask for them keep the answers here: one lookup.

  Every write of class-level state moves `Native.Notify`'s version, and defining a
  method moves `MethodCache`'s: facts are for the versions they were worked out at.
  They mustn't depend on anything else, such as what one thread has set.

  Kept as persistent terms, which are read without copying. Replacing one makes the
  VM scan every process, so facts that went stale are replaced once a second at most;
  meanwhile each process works them out for itself.
  """
  require RuBEAM.PD, as: PD
  alias RuBEAM.Native.Notify

  @missing {:sym, "__missing__"}
  @every 1000

  @doc """
  the facts `ns` of the class, or :__missing__ (work them out and `keep` them); `on` is
  :methods for ones that depend on which methods there are, and on no setting. An object in place of the
  class: one that was extended has facts of its own.
  """
  def get(ns, class, on \\ nil)
  def get(ns, %RuBEAM.Obj{class: c}, on), do: get(ns, {:class, c}, on)

  def get(ns, {:class, c}, on) do
    key = {__MODULE__, ns, c}
    notify = if on == nil, do: Notify.version()
    methods = RuBEAM.MethodCache.version()

    case :persistent_term.get(key, nil) do
      {^notify, ^methods, _, facts} ->
        facts

      _ ->
        case PD.get(key) do
          {^notify, ^methods, facts} ->
            facts

          _ ->
            # (working them out may change a setting itself, the first time: they're
            # stale then, and the next to ask does it again)
            PD.put({key, :at}, {notify, methods})
            @missing
        end
    end
  end

  @doc "keeps the facts, worked out since `get` said they were missing; returns them"
  def keep(ns, class, facts, on \\ nil)
  def keep(ns, %RuBEAM.Obj{class: c}, facts, on), do: keep(ns, {:class, c}, facts, on)

  def keep(ns, {:class, c}, facts, on) do
    key = {__MODULE__, ns, c}
    notify = if on == nil, do: Notify.version()
    methods = RuBEAM.MethodCache.version()

    # (nil when working them out asked for them too, and kept them)
    if PD.delete({key, :at}) == {notify, methods} do
      now = System.monotonic_time(:millisecond)

      case :persistent_term.get(key, nil) do
        nil -> RuBEAM.Once.put(key, {notify, methods, now, facts})
        {_, _, at, _} when now - at >= @every -> :persistent_term.put(key, {notify, methods, now, facts})
        _ -> PD.put(key, {notify, methods, facts})
      end
    end

    facts
  end
end
