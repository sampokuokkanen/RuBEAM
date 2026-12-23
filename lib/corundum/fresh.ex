defmodule Corundum.Fresh do
  @moduledoc """
  Names for what compiling adds to a program (temporaries, hidden methods,
  throw tags): unique in the program, and the same each time it's compiled.

  A class whose generated code is what it was at the last compile isn't
  compiled again (see Corundum.Cache), so a name mustn't depend on what else is
  in the program: numbered by one counter, an edit renamed everything after it.
  """

  @lines {__MODULE__, :lines}
  @scope {__MODULE__, :scope}
  @method {__MODULE__, :method}

  @doc "Starts a program: what's named next is named as in any other compile of it"
  def reset do
    Process.delete(@lines)
    Process.delete(@scope)
    :ok
  end

  @doc """
  An id for something made from source line `line`. Lines carry their file (see
  Corundum.Loader), so it's the program's only one: the line, and how many the
  line has had.
  """
  def id(line) do
    seen = Process.get(@lines, %{})
    n = Map.get(seen, line, 0)
    Process.put(@lines, Map.put(seen, line, n + 1))
    "#{line}x#{n}"
  end

  @doc """
  An id for something in the code being generated (see scoped/2). It says which
  class it's in: a tag is thrown through other classes' methods, which mustn't
  take it for one of theirs.
  """
  def id do
    {scope, n} = Process.get(@scope, {"0", 0})
    Process.put(@scope, {scope, n + 1})
    "#{scope}_#{n}"
  end

  # A name is an atom, which the VM keeps for good, a million at most. With the
  # class in them, the temporaries were nine tenths of the 912,000 that compiling
  # ActiveRecord and Action Pack took. So a method numbers its own, from 0, and
  # all methods share the names.

  @doc "Runs `fun`, which generates a method (one inside another goes on with its numbers)"
  def in_method(fun) do
    if Process.get(@method) do
      fun.()
    else
      Process.put(@method, {0, %{}})

      try do
        fun.()
      after
        Process.delete(@method)
      end
    end
  end

  @doc "An id for a local variable of the code being generated"
  def local do
    case Process.get(@method) do
      {n, names} ->
        Process.put(@method, {n + 1, names})
        n

      # (outside any method: it may end up inside one, next to its own)
      nil ->
        {scope, n} = Process.get(@scope, {"0", 0})
        Process.put(@scope, {scope, n + 1})
        if scope == "0", do: "0_#{n}", else: "x#{n}"
    end
  end

  @doc "The method's name for a local the compiler added to the source (`__arg…`), which has an id of the program's"
  def hidden(name) do
    case Process.get(@method) do
      {_, %{^name => short}} ->
        short

      {n, names} ->
        short = "__h#{map_size(names)}"
        Process.put(@method, {n, Map.put(names, name, short)})
        short

      nil ->
        name
    end
  end

  @doc """
  A tag to throw, for quoted code: a placeholder, made an atom by tag_atom/1
  where the code kept it. Every method and block has one, few throw it.
  """
  def tag(kind), do: {:__rb_tag__, [], ["#{kind}_#{id()}"]}
  def tag_atom({:__rb_tag__, _, [name]}), do: String.to_atom(name)
  def tag_atom(other), do: other

  @doc "Runs `fun`, which generates the code of `unit` (a class, an eval'd module)"
  def scoped(unit, fun) do
    # (not the name itself: an atom has 255 characters at most)
    hash = :crypto.hash(:sha256, :erlang.term_to_binary(unit)) |> binary_part(0, 8) |> Base.encode16(case: :lower)
    prev = Process.put(@scope, {hash, 0})

    try do
      fun.()
    after
      if prev, do: Process.put(@scope, prev), else: Process.delete(@scope)
    end
  end
end
