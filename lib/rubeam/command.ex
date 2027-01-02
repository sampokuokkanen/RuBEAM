defmodule RuBEAM.Command do
  @moduledoc """
  `system`, `` `cmd` `` and `$?`: commands run in processes of their own. As in
  CRuby, a string without shell syntax is run directly, any other by sh.

  `$?` is the last command's status in this process (a Process::Status), as
  CRuby keeps it per thread.
  """
  alias RuBEAM.{Obj, RubyError}

  # words only sh knows (CRuby's process.c): such a command goes to it
  @sh_words ~w(! . : break case continue do done elif else esac eval exec exit export fi for if in
               readonly return set shift then times trap unset until while)

  @doc "`` `cmd` ``: what it printed"
  def capture(cmd) do
    case plan([cmd]) do
      {:missing, name} -> not_found(name)
      {exe, args, _} -> run(exe, args, [], [:stream, :use_stdio], [])
    end
  end

  @doc "`system(env, cmd, *args, out:, err:, chdir:, exception:)`: true, false, or nil when it can't be run"
  def system(args, kw) do
    {env, args} = case args do [{:hash, e} | rest] -> {e, rest}; [{:mhash, _, _} = e | rest] -> {elem(RuBEAM.Values.hn(e), 1), rest}; _ -> {[], args} end
    if args == [], do: RubyError.raise!("ArgumentError", "wrong number of arguments (given 0, expected 1+)")
    {raise?, kw} = List.keytake(kw, {:sym, "exception"}, 0) |> case do {{_, v}, rest} -> {v not in [nil, false], rest}; nil -> {false, kw} end
    {dir, kw} = List.keytake(kw, {:sym, "chdir"}, 0) |> case do {{_, d}, rest} -> {[cd: str(d)], rest}; nil -> {[], kw} end
    redirects = Enum.map(kw, &redirect/1)

    case plan(args) do
      {:missing, name} ->
        put_status(nil, 127)
        if raise?, do: not_found(name), else: nil

      {exe, argv, shown} ->
        {exe, argv} = redirected(exe, argv, redirects)
        # (the command has the program's own input and output, not a pipe)
        run(exe, argv, env, [:nouse_stdio | dir], [])
        code = exit_code()
        if raise? and code != 0, do: RubyError.raise!("RuntimeError", "Command failed with exit #{code}: #{shown}")
        code == 0
    end
  end

  @doc "`$?`, `Process.last_status`: nil before the first command"
  def last_status, do: Process.get(:rubeam_child_status)

  @doc "Process.uid and the like, which the BEAM doesn't tell: asked of `id` once"
  def id(flags) do
    case :persistent_term.get({:rubeam_id, flags}, nil) do
      nil ->
        {out, 0} = System.cmd("id", flags)
        n = out |> String.trim() |> String.to_integer()
        :persistent_term.put({:rubeam_id, flags}, n)
        n

      n ->
        n
    end
  end

  defp exit_code, do: Bitwise.bsr(last_status().ivars.__status, 8)

  defp put_status(pid, code),
    do: Process.put(:rubeam_child_status, %Obj{class: "Process::Status", ivars: %{__pid: pid, __status: Bitwise.bsl(code, 8)}})

  defp not_found(name), do: RubyError.raise!("Errno::ENOENT", "No such file or directory - #{name}")

  # {executable, its arguments, the command as an error names it}
  defp plan([one]) do
    cmd = str(one)
    words = String.split(cmd)

    cond do
      words == [] -> {:missing, cmd}
      String.match?(cmd, ~r/[*?{}\[\]<>()~&|\\$;'`"\n#=%]/) or hd(words) in @sh_words -> {"/bin/sh", ["-c", cmd], cmd}
      true -> direct(words)
    end
  end

  defp plan([[cmd, _argv0] | args]), do: direct(Enum.map([cmd | args], &str/1))
  defp plan(args), do: direct(Enum.map(args, &str/1))

  defp direct([name | args]) do
    exe = if String.contains?(name, "/"), do: (if File.regular?(name), do: Path.expand(name)), else: System.find_executable(name)
    if exe, do: {exe, args, name}, else: {:missing, name}
  end

  defp redirect({k, v}) do
    fd = case k do {:sym, "out"} -> "1"; {:sym, "err"} -> "2"; {:sym, "in"} -> "0"; {:io, :stdio} -> "1"; {:io, :standard_error} -> "2"; _ -> unsupported(k) end

    case v do
      [{:sym, "child"}, {:sym, "out"}] -> {:dup, "#{fd}>&1"}
      [{:sym, "child"}, {:sym, "err"}] -> {:dup, "#{fd}>&2"}
      {:sym, "out"} -> {:dup, "#{fd}>&1"}
      {:sym, "err"} -> {:dup, "#{fd}>&2"}
      {:io, :stdio} -> {:dup, "#{fd}>&1"}
      {:io, :standard_error} -> {:dup, "#{fd}>&2"}
      {:sym, "close"} -> {:dup, "#{fd}>&-"}
      path when is_binary(path) -> {:file, if(fd == "0", do: "0<", else: "#{fd}>"), path}
      [path, "w"] when is_binary(path) -> {:file, "#{fd}>", path}
      [path, "a"] when is_binary(path) -> {:file, "#{fd}>>", path}
      _ -> unsupported(k)
    end
  end

  defp unsupported({:sym, k}), do: RubyError.raise!("NotImplementedError", "system with #{k}: like this: out:, err: and in: take a path, :out, :err or [:child, :out], and chdir: a directory")
  defp unsupported(_), do: RubyError.raise!("NotImplementedError", "system with this option: use out:, err:, in:, chdir: or exception:")

  # sh opens the files, then becomes the command
  defp redirected(exe, argv, []), do: {exe, argv}

  defp redirected(exe, argv, redirects) do
    # (files first: `err: [:child, :out]` follows where out went)
    {files, dups} = Enum.split_with(redirects, &(elem(&1, 0) == :file))
    paths = for {:file, _, p} <- files, do: Path.expand(p)
    opens = files |> Enum.with_index(1) |> Enum.map_join(" ", fn {{:file, op, _}, i} -> "#{op}\"$#{i}\"" end)
    script = "exec #{opens} #{Enum.map_join(dups, " ", &elem(&1, 1))}; shift #{length(paths)}; exec \"$@\""
    {"/bin/sh", ["-c", script, "sh"] ++ paths ++ [exe | argv]}
  end

  defp run(exe, args, env, opts, acc) do
    env = for {k, v} <- env, do: {String.to_charlist(str(k)), if(v == nil, do: false, else: String.to_charlist(str(v)))}
    port = Port.open({:spawn_executable, exe}, [:binary, :exit_status, args: args, env: env] ++ opts)
    pid = case Port.info(port, :os_pid) do {:os_pid, p} -> p; _ -> nil end
    collect(port, pid, acc)
  end

  defp collect(port, pid, acc) do
    receive do
      {^port, {:data, d}} ->
        collect(port, pid, [acc | d])

      {^port, {:exit_status, code}} ->
        # (its exit signal, in a process that traps them)
        receive do {:EXIT, ^port, _} -> :ok after 0 -> :ok end
        put_status(pid, code)
        # (it may have made files)
        RuBEAM.Native.Files.made(nil)
        IO.iodata_to_binary(acc)
    after
      # (left running, as CRuby leaves it)
      RuBEAM.Native.Deadline.clip(:infinity) ->
        Port.close(port)
        RuBEAM.Native.Deadline.check!()
        collect(port, pid, acc)
    end
  end

  defp str(s) when is_binary(s), do: s
  defp str(%Obj{ivars: %{__value__: s}}) when is_binary(s), do: s
  defp str(x), do: RubyError.raise!("TypeError", "no implicit conversion of #{RuBEAM.Values.shown_class(RuBEAM.Values.class_of(x))} into String")
end
