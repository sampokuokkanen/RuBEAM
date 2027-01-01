defmodule RuBEAM.Compiler.SharedObjects do
  @moduledoc """
  An object that all of a program's threads use at once, as Ruby programs write
  one: its `initialize` makes a Mutex or a Monitor, and a constant or a class holds it.

      class ResponseCache
        INSTANCE = new
        def initialize = (@mutex = Mutex.new; @entries = {})
        def self.default = @default ||= new
      end

  Under value semantics each reader of the constant or of the class's variable, and each request, had a copy
  of its own, and what one wrote was lost. Such a class becomes a holder
  (`RuBEAM.Holder`), and its objects keep their instance variables in a
  table every process reads and writes. The class's locks then have something to
  guard, and do (`RuBEAM::SharedMutex`, shims/thread.rb).

  Both are needed: an object kept there without a lock is a value as ever. Of a class with one
  that is kept there, and of those under it, every object is shared, wherever it's made (as with
  `RuBEAM::Shared`, and never freed, as those aren't): which of them gets there isn't known as it's
  made (`new.tap { … }`, `new(Cache.new(nil))`), and another that's given to a thread is used there too.

  What a class or a module keeps itself (`@tables`, `@@tables`) is every thread's as
  well, so a lock kept there is a real one too: `LOCK = Mutex.new`, `@lock = Mutex.new` in
  the class's body or a method of the class, `@@lock = Mutex.new` anywhere.
  """
  alias RuBEAM.Compiler.Namespaces

  @locks %{"Mutex" => "RuBEAM::SharedMutex", "Thread::Mutex" => "RuBEAM::SharedMutex", "Monitor" => "RuBEAM::SharedMonitor"}

  @doc "The flattened statements (full names), with such classes and constants marked"
  def run(stmts) do
    classes = for %{"type" => "class_node", "name" => c} <- stmts, into: MapSet.new(), do: c
    # (a program's own App::Monitor)
    Process.put(__MODULE__, for(c <- classes, c not in ["Thread::Mutex", "Thread::Monitor"], String.contains?(c, "::"), do: c |> String.split("::") |> List.last(), into: MapSet.new()))
    stmts = Enum.map(stmts, &class_locks/1)

    sups = for %{"type" => "class_node", "name" => c, "superclass" => %{} = s} <- stmts, name = made_of(s, [c], classes), into: %{}, do: {c, name}

    own_lock =
      for %{"type" => "class_node", "name" => c, "body" => %{"body" => body}} when is_list(body) <- stmts,
          Enum.any?(body, &makes_lock?/1),
          into: MapSet.new(),
          do: c

    # (`RuBEAM::Shared`: every object of the class)
    always = for %{"type" => "class_node", "name" => c} = n <- stmts, "RuBEAM::Shared" in (n["__includes"] || []), do: c

    kept =
      for %{"type" => "constant_write_node", "name" => name, "value" => v} = w <- stmts,
          c = made(v, w["__lex"], classes), c != nil, Enum.any?(line(c, sups), &MapSet.member?(own_lock, &1)), into: %{}, do: {name, c}

    # (`@default ||= new` in a method of the class, `@@default = new`)
    Process.put({__MODULE__, :kept}, MapSet.new())
    lockers = for c <- classes, Enum.any?(line(c, sups), &MapSet.member?(own_lock, &1)), into: MapSet.new(), do: c
    stmts = if MapSet.size(lockers) == 0, do: stmts, else: (Process.put({__MODULE__, :find}, {classes, lockers}); Enum.map(stmts, &class_locks/1))
    Process.delete({__MODULE__, :find})

    shared = for c <- always ++ Map.values(kept) ++ MapSet.to_list(Process.delete({__MODULE__, :kept})), into: MapSet.new(), do: c
    # (a lock a superclass makes, too, and one of a subclass, whose objects are shared as well)
    locks = for c <- classes, line = line(c, sups), Enum.any?(line, &MapSet.member?(shared, &1)), a <- line, into: MapSet.new(), do: a

    if MapSet.size(shared) == 0, do: stmts, else: mark(stmts, shared, locks)
  end

  @class_writes ~w(constant_write_node constant_or_write_node __cvar_set)
  @ivar_writes ~w(instance_variable_write_node instance_variable_or_write_node)

  # The locks first; then, with :find set, the objects that have one.
  defp class_locks(%{"type" => t, "body" => %{"body" => body} = b} = n) when t in ["class_node", "module_node"] and is_list(body) do
    Process.put({__MODULE__, :in}, {n["name"], n["__lex"] || [n["name"]]})
    # (`extend self`, `module_function`: the module's methods are its own)
    own = if Enum.any?(body, &extends_self?/1), do: :self, else: :object
    %{n | "body" => %{b | "body" => Enum.map(body, &kept_locks(&1, own, :self))}}
  end

  # (an empty body)
  defp class_locks(%{"type" => t} = n) when t in ["class_node", "module_node"], do: n
  defp class_locks(n), do: kept_locks(n, :object, :object)

  # defs: whose instance variables a `def` here writes; at: whose this code writes
  defp kept_locks(%{"type" => t, "value" => %{} = v} = n, defs, at) when t in @class_writes or (t in @ivar_writes and at == :self) do
    kept = kept_value(v, defs, at)
    # (`@lock ||= Mutex.new`: two threads that come first at once must get the same one)
    n = if t == "instance_variable_or_write_node" and kept != v, do: Map.put(n, "__made_once", true), else: n
    %{n | "value" => kept}
  end

  # `self.lock = Mutex.new`
  defp kept_locks(%{"type" => "call_node", "receiver" => %{"type" => "self_node"}, "name" => name, "arguments" => %{"arguments" => [v]} = args} = n, defs, :self) do
    if String.match?(name, ~r/\A\w+=\z/),
      do: %{n | "arguments" => %{args | "arguments" => [kept_value(v, defs, :self)]}},
      else: inside(n, defs, :self)
  end

  defp kept_locks(%{"type" => "def_node", "receiver" => %{"type" => "self_node"}} = n, _, _), do: inside(n, :object, :self)
  defp kept_locks(%{"type" => "def_node"} = n, defs, _), do: inside(n, :object, defs)
  # (a statement of a class's body, which runs as the class)
  defp kept_locks(%{"type" => "__module_stmt"} = n, _, _), do: inside(n, :object, :self)
  defp kept_locks(%{"type" => "singleton_class_node"} = n, _, _), do: inside(n, :self, :object)
  defp kept_locks(%{"type" => t} = n, _, _) when t in ["class_node", "module_node"], do: class_locks(n)
  defp kept_locks(%{} = n, defs, at), do: inside(n, defs, at)
  defp kept_locks(l, defs, at) when is_list(l), do: Enum.map(l, &kept_locks(&1, defs, at))
  defp kept_locks(x, _, _), do: x

  # what a value kept there is, or holds: `Mutex.new.freeze`, `@lock || Mutex.new`, `{users: Mutex.new}`
  defp kept_value(%{"type" => t} = n, defs, at) do
    kept = &kept_value(&1, defs, at)

    case n do
      %{"type" => "call_node", "name" => "freeze", "receiver" => %{} = r} -> %{n | "receiver" => kept.(r)}
      %{"type" => "parentheses_node", "body" => %{} = b} -> %{n | "body" => kept.(b)}
      %{"type" => "begin_node", "statements" => %{} = b} -> %{inside(n, defs, at) | "statements" => kept.(b)}
      %{"type" => "statements_node", "body" => [_ | _] = b} -> %{n | "body" => Enum.map(Enum.drop(b, -1), &kept_locks(&1, defs, at)) ++ [kept.(List.last(b))]}
      %{"left" => l, "right" => r} when t in ["or_node", "and_node"] -> %{n | "left" => kept.(l), "right" => kept.(r)}
      %{"elements" => es} when t in ["array_node", "hash_node"] and is_list(es) -> %{n | "elements" => Enum.map(es, kept)}
      %{"type" => "assoc_node", "value" => %{} = v} -> %{n | "value" => kept.(v)}
      _ -> if lock_new(n), do: locks(n), else: n |> kept_object(Process.get({__MODULE__, :find})) |> kept_locks(defs, at)
    end
  end

  defp kept_object(%{"type" => "call_node", "name" => "new"} = n, {classes, lockers}) do
    {owner, lex} = Process.get({__MODULE__, :in}) || {nil, []}
    # (`new` alone is the class's own)
    c = made(n, if(match?(%{"type" => t} when t != "self_node", n["receiver"]), do: lex, else: List.wrap(owner)), classes)

    if c != nil and MapSet.member?(lockers, c),
      # (changed, for the `||=` it's in)
      do: (Process.put({__MODULE__, :kept}, MapSet.put(Process.get({__MODULE__, :kept}), c)); Map.put(n, "__kept_object", true)),
      else: n
  end

  defp kept_object(n, _), do: n

  # (what was written somewhere else, in a module or another opening of the class, has the scopes of that place)
  defp inside(n, defs, at) do
    was = Process.get({__MODULE__, :in})
    if lex = n["__clex"] || n["__lex"], do: Process.put({__MODULE__, :in}, {elem(was || {nil, []}, 0), lex})
    n = each_inside(n, defs, at)
    Process.put({__MODULE__, :in}, was)
    n
  end

  defp each_inside(n, defs, at), do: Map.new(n, fn {k, v} -> {k, if(is_map(v) or is_list(v), do: kept_locks(v, defs, at), else: v)} end)

  defp extends_self?(%{"type" => "call_node", "name" => "extend", "receiver" => nil, "arguments" => %{"arguments" => [%{"type" => "self_node"}]}}), do: true
  defp extends_self?(%{"type" => "call_node", "name" => "module_function", "receiver" => nil}), do: true
  defp extends_self?(_), do: false

  defp makes_lock?(%{"type" => "def_node", "receiver" => nil, "name" => "initialize", "body" => body}), do: lock_ivar?(body)
  # (one that a prepended module's comes before)
  defp makes_lock?(%{"type" => "def_node", "name" => "__prepended_" <> n, "body" => body}), do: String.ends_with?(n, "initialize") and lock_ivar?(body)
  defp makes_lock?(_), do: false

  defp lock_ivar?(%{"type" => "instance_variable_write_node", "value" => v}), do: lock_new(v) != nil
  defp lock_ivar?(%{"type" => "def_node"}), do: false
  defp lock_ivar?(%{} = n), do: Enum.any?(Map.values(n), &lock_ivar?/1)
  defp lock_ivar?(l) when is_list(l), do: Enum.any?(l, &lock_ivar?/1)
  defp lock_ivar?(_), do: false

  defp lock_new(%{"type" => "call_node", "name" => "new", "arguments" => nil, "receiver" => %{} = r}),
    do: @locks[String.trim_leading(Namespaces.path_name(r) || "", "::")]

  defp lock_new(_), do: nil

  # the class whose `new` a constant's value is
  defp made(%{"type" => "call_node", "name" => "new", "receiver" => nil}, [owner | _], classes),
    do: if(MapSet.member?(classes, owner), do: owner)

  defp made(%{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "self_node"}} = n, lex, classes),
    do: made(%{n | "receiver" => nil}, lex, classes)

  defp made(%{"type" => "call_node", "name" => "new", "receiver" => %{} = r}, lex, classes), do: made_of(r, lex, classes)
  defp made(_, _, _), do: nil

  # a class and its superclasses
  defp line(nil, _), do: []
  defp line(c, sups), do: [c | line(sups[c], Map.delete(sups, c))]

  defp made_of(r, lex, classes) do
    case Namespaces.path_name(r) do
      nil -> nil
      "::" <> name -> if MapSet.member?(classes, name), do: name
      name -> Enum.find(Enum.map(lex || [], &(&1 && &1 <> "::" <> name)) ++ [name], &(&1 != nil and MapSet.member?(classes, &1)))
    end
  end

  defp mark(stmts, shared, locks) do
    Enum.map(stmts, fn
      %{"type" => "class_node", "name" => c, "body" => %{"body" => body} = b} = n when is_list(body) ->
        n = if MapSet.member?(locks, c), do: %{n | "body" => %{b | "body" => locks(body)}}, else: n
        if MapSet.member?(shared, c), do: Map.put(n, "__includes", Enum.uniq(["RuBEAM::Shared", "RuBEAM::Holder" | n["__includes"] || []])), else: n

      st ->
        st
    end)
  end

  defp const(path, line) do
    [top, name] = String.split(path, "::")
    root = %{"type" => "constant_path_node", "parent" => nil, "name" => top, "line" => line}
    %{"type" => "constant_path_node", "parent" => root, "name" => name, "line" => line}
  end

  defp locks(%{} = n) do
    case lock_new(n) do
      nil -> Map.new(n, fn {k, v} -> {k, locks(v)} end)
      lock -> %{n | "receiver" => lock_class(n["receiver"], const(lock, n["line"]), n["line"])}
    end
  end

  defp locks(l) when is_list(l), do: Enum.map(l, &locks/1)
  defp locks(x), do: x

  # Ruby looks the name up where it's written: only what it finds there, or in a superclass, is known to be Ruby's
  defp lock_class(%{"type" => "constant_read_node", "name" => name} = r, shared, l) do
    if MapSet.member?(Process.get(__MODULE__), name) do
      ruby = %{"type" => "constant_path_node", "parent" => nil, "name" => name, "line" => l}
      body = fn st -> %{"type" => "statements_node", "body" => [st], "line" => l} end
      own = %{"type" => "else_node", "line" => l, "statements" => body.(r)}
      test = %{"type" => "call_node", "receiver" => r, "name" => "equal?", "block" => nil, "line" => l, "arguments" => %{"type" => "arguments_node", "arguments" => [ruby], "line" => l}}
      %{"type" => "parentheses_node", "line" => l, "body" => body.(%{"type" => "if_node", "line" => l, "predicate" => test, "statements" => body.(shared), "subsequent" => own})}
    else
      shared
    end
  end

  defp lock_class(_, shared, _), do: shared
end
