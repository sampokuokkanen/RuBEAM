defmodule RuBEAM.Cold do
  @moduledoc """
  Slim classes: of a Rails app's compiled code, four fifths never run. So a class is
  compiled twice, whole and slim, and the slim one is what the VM loads. It has the
  methods programs are known to use (`RuBEAM.Cold.Used`) and a table of the names it
  leaves out. The first call to one of those loads the whole class in its place, for
  good: a wrong guess costs that load, and no call is slower after it.

  Both are the same module, so nothing else can tell them apart: the VM keeps a
  module's old code for the processes still in it. What a slim class calls of its own
  that isn't there, it calls as another module would, by the module's name.
  """

  @hook :"$handle_undefined_function"
  # a class with fewer functions to leave out stays whole
  @least 12

  @doc """
  The slim version of a class's quoted module, or nil to load the whole one. `used`:
  what's known to run (used/2); `own`: the methods the program itself has put in the
  class, which no list can know.
  """
  # (a quick compile has no list, nor has a program that isn't cached)
  def slim(_, nil, _), do: nil

  def slim({:defmodule, meta, [mod, [do: {:__block__, bm, body}]]}, used, own) do
    {defs, rest} = body |> flatten() |> Enum.split_with(&def?/1)
    class = class(mod)

    out =
      for d <- defs, elem(d, 0) == :def, {f, _} = k <- [key(d)], n = method(f), n != nil and n not in own, leave?(d, n, class, used), into: MapSet.new(), do: k

    if MapSet.size(out) < @least do
      nil
    else
      all = MapSet.new(defs, &key/1)
      {hook, defs} = Enum.split_with(defs, &(key(&1) == {@hook, 2}))
      private = for d <- defs, elem(d, 0) == :defp, into: MapSet.new(), do: key(d)
      stay = Enum.reject(defs, &(key(&1) in out or key(&1) in private))
      stay = stay ++ needed(stay, Enum.filter(defs, &(key(&1) in private)), all)
      # (whether it's a method's, by the number of arguments: Runtime.exported?)
      table = Macro.escape(Map.new(Enum.sort_by(out, fn {_, a} -> a == 4 end), fn {f, a} -> {f, a == 4} end))
      main = mod |> Atom.to_string() |> String.split(".C_") |> hd() |> String.to_atom()

      asked = [
        quote(do: def(__left_out__(f), do: :erlang.is_map_key(f, unquote(table)) and :erlang.map_get(f, unquote(table)))),
        quote do
          def unquote(@hook)(f, args) when is_map_key(unquote(table), f) do
            RuBEAM.Cold.load(__MODULE__, unquote(main), f)
            apply(__MODULE__, f, args)
          end
        end
      ]

      {:defmodule, meta, [mod, [do: {:__block__, bm, rest ++ Enum.map(stay, &through(&1, out, mod)) ++ asked ++ hook}]]}
    end
  end

  def slim(_, _, _), do: nil

  # A method that hands on to the class it's inherited from is left out when that
  # class's own is. Any other stays, but in the classes of Rails and the gems that
  # the list has: of the program's own, or a gem's it doesn't know, nothing is known.
  defp leave?(d, n, class, %{listed: listed, missed: missed}) do
    of = forward(d) || class
    in? = fn used, c -> is_map_key(used, c) and n in Map.fetch!(used, c) end
    is_map_key(listed, of) and not Enum.any?([of, class], &(in?.(listed, &1) or in?.(missed, &1)))
  end

  # `def rb_name(s, a, k, b), do: Owner.rb_name(s, a, k, b)`
  defp forward({:def, _, [{f, _, [_, _, _, _] = ps}, [do: {{:., _, [owner, f]}, _, ps}]]}) when is_atom(owner), do: class(owner)
  defp forward(_), do: nil

  # The method a function is of, as the list has it: "title" for rb_title, prb_title
  # and rb_title__plain, ".find" for rs_find. All of a method's stay when one is known to
  # run: which are called depends on what the caller knows. nil: always stays.
  defp method(f) do
    with n = Atom.to_string(f), false <- made_up?(n), [_, kind, name] <- Regex.run(~r/\A[a-z]*r([bs])_(.+?)(?:__plain)?\z/s, n) do
      if kind == "s", do: "." <> name, else: name
    else
      _ -> nil
    end
  end

  # (a block's or a template's, named by its line or its hash: no list can have it)
  defp made_up?(f), do: Regex.match?(~r/\d{5}|[0-9a-f]{12}/, f)

  @doc false
  def class(mod), do: mod |> Atom.to_string() |> String.split(".") |> List.last()

  defp flatten(l), do: Enum.flat_map(l, fn {:__block__, _, b} -> flatten(b); nil -> []; x -> [x] end)

  defp def?({d, _, [_ | _]}) when d in [:def, :defp], do: true
  defp def?(_), do: false

  defp key({_, _, [{:when, _, [h | _]} | _]}), do: name(h)
  defp key({_, _, [h | _]}), do: name(h)
  defp name({n, _, a}), do: {n, if(is_list(a), do: length(a), else: 0)}

  # the private functions that what stays calls, and those that they call
  defp needed(_, [], _), do: []

  defp needed(from, private, all) do
    called = calls(from, all)
    {found, others} = Enum.split_with(private, &(key(&1) in called or key(&1) == {:env, 0}))
    if found == [], do: [], else: found ++ needed(found, others, all)
  end

  defp calls(defs, all) do
    for {_, _, [_ | body]} <- defs, reduce: MapSet.new() do
      acc ->
        body
        |> Macro.prewalk(acc, fn x, acc ->
          k = own_call(x)
          {x, if(k != nil and k in all, do: MapSet.put(acc, k), else: acc)}
        end)
        |> elem(1)
    end
  end

  # `name(…)`, `&name/2`: a function of the module itself
  defp own_call({:/, _, [{n, _, c}, a]}) when is_atom(n) and is_atom(c) and is_integer(a), do: {n, a}
  defp own_call({n, _, a}) when is_atom(n) and is_list(a), do: {n, length(a)}
  defp own_call(_), do: nil

  # A call to what was left out goes by the module's name: the VM asks the hook, and
  # finds the whole class's own once that is loaded.
  defp through({d, m, [h | body]}, out, mod) do
    {d, m, [h | Macro.prewalk(body, fn x ->
      if own_call(x) in out do
        case x do
          {:/, m, [{n, nm, _}, a]} -> {:/, m, [{{:., nm, [mod, n]}, [{:no_parens, true} | nm], []}, a]}
          {n, m, args} -> {{:., m, [mod, n]}, m, args}
        end
      else
        x
      end
    end)]}
  end

  # --- loading the whole class --------------------------------------------------

  @doc "Loads the whole class in place of its slim version: called by that, for its function f"
  def load(mod, main, f) do
    loader = Process.whereis(__MODULE__) || start()
    ref = Process.monitor(loader)
    send(loader, {:load, self(), ref, mod, main, f})

    receive do
      {^ref, :ok} -> Process.demonitor(ref, [:flush])
      {^ref, {:error, why}} -> (Process.demonitor(ref, [:flush]); raise "can't load the whole of #{inspect(mod)}: #{inspect(why)}")
      {:DOWN, ^ref, _, _, why} -> raise "can't load the whole of #{inspect(mod)}: #{inspect(why)}"
    end
  end

  # One process loads them all: two that loaded a class at once would leave the VM
  # with no room for the slim version's old code, which others may be running.
  defp start do
    me = self()

    pid =
      spawn(fn ->
        registered? = try do: Process.register(self(), __MODULE__), rescue: (ArgumentError -> false)
        send(me, {self(), registered?})
        if registered?, do: loop()
      end)

    receive do: ({^pid, _} -> Process.whereis(__MODULE__) || start())
  end

  defp loop do
    receive do
      {:load, from, ref, mod, main, f} ->
        # (in a process of its own: a big class leaves megabytes on the heap)
        {pid, m} = spawn_monitor(fn -> exit({:loaded, whole(mod, main, f)}) end)
        receive do: ({:DOWN, ^m, _, ^pid, why} -> send(from, {ref, case why do {:loaded, r} -> r; other -> {:error, other} end}))
        loop()
    end
  end

  defp whole(mod, main, f) do
    # (loaded for another process while this one waited)
    if :erlang.function_exported(mod, :__left_out__, 1) do
      with {:ok, beam} <- RuBEAM.Cache.whole(main, mod),
           prepared when not is_tuple(prepared) <- :erlang.prepare_loading(mod, beam),
           :ok <- :erlang.finish_loading([prepared]) do
        RuBEAM.Cache.missed(main, mod, method(f))
        :ok
      else
        e -> {:error, e}
      end
    else
      :ok
    end
  end

  # --- what's known to run -------------------------------------------------------

  @doc """
  What's known to run, as %{class => MapSet of methods}: the list RuBEAM comes
  with, without the program's own classes (`own`: another's Post isn't this one's), and
  what this program was seen to call that wasn't in it.
  """
  def used(main, own) do
    own = Enum.map(own, &("C_" <> String.replace(&1, "::", "__")))
    %{listed: Map.drop(shipped(), own), missed: main |> RuBEAM.Cache.misses() |> parse()}
  end

  defp shipped do
    parse(chosen() || RuBEAM.Cold.Used.text())
  end

  @doc "The list that RUBEAM_USED names, or nil"
  def chosen do
    case System.get_env("RUBEAM_USED") do
      f when f in [nil, ""] -> nil
      f -> File.read!(f)
    end
  end

  # `Class name .class_method …` a line
  defp parse(text) do
    for line <- String.split(text, "\n", trim: true), [class | ms] = String.split(line, " ", trim: true), reduce: %{} do
      acc -> Map.update(acc, class, MapSet.new(ms), &MapSet.union(&1, MapSet.new(ms)))
    end
  end

  @doc "Writes ran/0 to a directory, a file for each process (bench/used.sh puts them together)"
  def record(dir), do: File.write!(Path.join(dir, "#{System.pid()}.used"), ran())

  @doc """
  The methods of the program's classes that have run, a class a line.
  Needs a VM that counts them: ERL_FLAGS="+JPcover function" (bench/used.sh).
  """
  def ran do
    for mod <- :erlang.loaded(), String.starts_with?(Atom.to_string(mod), "Elixir.RuBEAM.Prog."), String.contains?(Atom.to_string(mod), ".C_"),
        ms = for({{f, _}, true} <- :code.get_coverage(:function, mod), n = method(f), n != nil and not String.contains?(n, [" ", "\n"]), uniq: true, do: n) do
      Enum.join([class(mod) | Enum.sort(ms)], " ")
    end
    |> Enum.sort()
    |> Enum.map_join(&(&1 <> "\n"))
  end
end
