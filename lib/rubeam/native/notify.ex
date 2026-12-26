defmodule RuBEAM.Native.Notify do
  require RuBEAM.PD, as: PD

  @moduledoc """
  What keeps Fanout#groups_for's and listening?'s answers (shims/patches/active_support/notifications/fanout.after.rb):
  which subscribers hear an event depends on settings that change rarely
  (subscriptions, logger levels, the event reporter's subscribers), and working
  it out took ~10 µs an instrumented event, most of a request's instrumenting.

  A version that every process reads (an atomics counter: bumping it doesn't
  make the VM scan every process, as a persistent_term write would) is bumped
  by whatever changes those settings for everyone (`Logger#level=`,
  `EventReporter#subscribe`, …). What a process sees alone or what is worked
  out each time (a logger's local level inside `silence`, debug mode, a log
  level's `if:` condition) taints the answer being worked out: it is used, not
  kept.
  """

  defp counter do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        a = :atomics.new(1, signed: false)
        :persistent_term.put(__MODULE__, a)
        a

      a ->
        a
    end
  end

  def version, do: :atomics.get(counter(), 1)
  def bump, do: (:atomics.add(counter(), 1, 1); nil)

  @doc "starts working out an answer: nothing has tainted it yet"
  def begin_answer, do: (PD.put({__MODULE__, :tainted}, false); PD.put({__MODULE__, :at}, version()); nil)

  @doc """
  the answer kept in `map` (a Concurrent::Map's SharedMap) for `key`, if it was
  worked out at this version and this process has no setting of its own; else
  :__missing__. One call for what an event asks twice (groups_for, listening?)
  """
  def kept(map, key) do
    if local?() do
      {:sym, "__missing__"}
    else
      at = version()

      case RuBEAM.Native.SharedMap.get(map, key) do
        {__MODULE__, ^at, found} -> found
        _ -> {:sym, "__missing__"}
      end
    end
  end

  @doc "keeps `found`, worked out since begin_answer, unless tainted or worked out alone; returns it"
  def keep(map, key, found) do
    if not tainted?() and not local?(),
      do: RuBEAM.Native.SharedMap.put(map, key, {__MODULE__, PD.get({__MODULE__, :at}), found})

    found
  end

  @doc "what's being worked out depends on something not to keep"
  def taint, do: (PD.put({__MODULE__, :tainted}, true); nil)

  def tainted?, do: PD.get({__MODULE__, :tainted}) == true

  @doc """
  this process has (`on`) or no longer has a setting of its own under `key`
  (a logger's local level, `with_debug`, EXPLAIN collecting): while any is set,
  answers are neither read nor kept. Counted, for nested blocks.
  """
  def local(key, on) do
    m = PD.get({__MODULE__, :local}) || %{}
    n = Map.get(m, key, 0) + if(on, do: 1, else: -1)
    PD.put({__MODULE__, :local}, if(n > 0, do: Map.put(m, key, n), else: Map.delete(m, key)))
    nil
  end

  @doc "set it once, as a value (a local level: set or not, however often it's written)"
  def local_set(key, on) do
    m = PD.get({__MODULE__, :local}) || %{}
    PD.put({__MODULE__, :local}, if(on, do: Map.put(m, key, 1), else: Map.delete(m, key)))
    nil
  end

  def local?, do: (m = PD.get({__MODULE__, :local})) != nil and m != %{}
end
