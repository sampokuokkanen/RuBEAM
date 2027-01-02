defmodule RuBEAM.CLI do
  @moduledoc """
  rubeam [--interp | --show-elixir] FILE.rb
  rubeam [--interp | --show-elixir] -e 'code'
  rubeam serve [config.ru] [-p PORT] [-o HOST]

  `serve` runs a Rack app (config.ru, default ./config.ru) on RuBEAM's OTP
  HTTP server.

  Programs are compiled to BEAM bytecode by default. Programs using constructs the
  compiler doesn't support yet fall back to the interpreter (with a notice when
  RUBEAM_VERBOSE is set).
  """
  alias RuBEAM.{Compiler, Interpreter, Parser, RubyError}

  @usage """
  usage: rubeam [options] FILE.rb [arguments]
         rubeam [options] -e CODE [arguments]
         rubeam serve [config.ru] [-p PORT] [-o HOST]

  Compiles and runs a Ruby program on the BEAM, or serves a Rack or Rails app.
  The compiled program is kept, so the next run starts sooner.

    -e CODE         run the code given
    -I DIR          add a directory to the load path
    --compile       only the compiler: say what it can't compile yet
    --interp        only the interpreter
    --show-elixir   print the generated Elixir, then run
    -h, --help      this text
    -v, --version   the version

  serve:
    -p, --port PORT   the port to listen on (9292)
    -o, --host HOST   the address to listen on (0.0.0.0)

  RUBEAM_VERBOSE=1 says why a program runs on the interpreter.
  RUBEAM_NO_CACHE=1 compiles from scratch.
  """

  def main(argv) do
    Process.put(:rubeam_argv, argv)
    # (the escript starts no application of its own, mix.exs: Elixir's Logger
    # formats what libraries log, the rest start where they're used, the server
    # its own)
    {:ok, _} = Application.ensure_all_started(:logger)
    # the command line uses the compile cache (RuBEAM.Cache); library callers
    # (tests) compile every time unless they ask for it
    {opts, rest} = flags(argv, %{mode: :auto, show: false, load_path: [], cache: RuBEAM.Cache.enabled?()})

    status =
      case rest do
        # (an app isn't interpreted: what doesn't compile is said)
        ["serve" | args] -> serve(args, if(opts.mode == :auto, do: %{opts | mode: :compile}, else: opts))
        ["-e", code | args] -> (RuBEAM.Runtime.argv_write(args); run_source(code, "-e", opts))
        [h | _] when h in ["-h", "--help"] -> (IO.write(@usage); 0)
        [v | _] when v in ["-v", "--version"] -> (IO.puts(version()); 0)
        ["-" <> _ = option | _] -> (IO.puts(:stderr, "rubeam: no option #{option}\n\n" <> @usage); 2)
        [path | args] -> (RuBEAM.Runtime.argv_write(args); run_file(path, opts))
        [] -> (IO.write(:stderr, @usage); 2)
      end

    if status != 0, do: System.halt(status)
  end

  defp version do
    g = RuBEAM.Values.globals()
    "rubeam #{g["RUBY_ENGINE_VERSION"]} (Ruby #{g["RUBY_VERSION"]}) on Erlang/OTP #{System.otp_release()}, Elixir #{System.version()}"
  end

  defp flags(["--interp" | rest], o), do: flags(rest, %{o | mode: :interp})
  defp flags(["--compile" | rest], o), do: flags(rest, %{o | mode: :compile})
  defp flags(["--show-elixir" | rest], o), do: flags(rest, %{o | show: true})
  defp flags(["--views", dir | rest], o), do: flags(rest, Map.update(o, :views, [dir], &(&1 ++ [dir])))
  defp flags(["-I", dir | rest], o), do: flags(rest, %{o | load_path: o.load_path ++ [dir]})
  defp flags(["-I" <> dir | rest], o) when dir != "", do: flags(rest, %{o | load_path: o.load_path ++ [dir]})
  defp flags(rest, o), do: {o, rest}

  @doc """
  `rubeam serve config.ru`: the rackup file becomes the block of a
  Rack::Builder, at compile time (no eval), and the app runs on
  RuBEAM::Server. Line numbers in config.ru are unchanged.
  """
  def serve([h | _], _opts) when h in ["-h", "--help"], do: (IO.write(@usage); 0)

  def serve(args, opts) do
    {port, host, rest} = serve_flags(args, "9292", "0.0.0.0", [])
    path = List.first(rest) || "config.ru"

    case File.read(path) do
      {:ok, src} ->
        {before, src} = before_builder(src, path)

        code =
          ~s(require "rack"; require "rubeam/server"; ) <> before <> "::RuBEAM::Server.run(::Rack::Builder.new do; " <>
            src <> ~s(\nend.to_app, Port: #{String.to_integer(port)}, Host: #{inspect(host)}\))

        with 0 <- compile_apart(code, path, opts), do: run_source(code, path, opts)

      {:error, _} ->
        IO.puts(:stderr, "rubeam serve: no #{path}")
        2
    end
  end

  # What a rackup file does before it builds the app (`ENV["X"] ||= "1"`, then `require_relative "config/environment"`) stays
  # out of the block: what a block requires is run before it starts. Only what means the same out of it, where `self` isn't the
  # builder, and up to a local variable that the block would assign again, which it couldn't do.
  @doc false
  def before_builder(src, path) do
    sts = statements(src, path)
    split(src, path, sts, sts |> outside([]) |> assigned_once(sts))
  rescue
    # (a file without an app, or that doesn't parse, is told of as it's compiled)
    _ -> {"", src}
  end

  defp statements(src, path), do: Parser.parse_string!(src, path)["statements"]["body"] || []

  defp split(src, _, _, 0), do: {"", src}

  defp split(src, path, sts, n) do
    {above, below} = src |> String.split("\n") |> Enum.split(Enum.at(sts, n)["line"] - 1)
    above = Enum.map_join(above, &(&1 <> "\n"))
    # (`x = 1; run app` on one line: all of the line in the block)
    if length(statements(above, path)) == n, do: {above, Enum.join(below, "\n")}, else: split(src, path, sts, n - 1)
  end

  # how many statements can be outside (`defs`: the methods they define)
  defp outside([%{"type" => "def_node", "receiver" => nil, "name" => n} = st | rest], defs),
    do: if(same_outside?(st["body"], [n | defs]) and same_outside?(st["parameters"], defs), do: 1 + outside(rest, [n | defs]), else: 0)

  defp outside([st | rest], defs), do: if(same_outside?(st, defs), do: 1 + outside(rest, defs), else: 0)
  defp outside([], _), do: 0

  defp assigned_once(n, sts) do
    {above, below} = Enum.split(sts, n)
    again = RuBEAM.Mutation.reassigned(below)
    case Enum.find_index(above, &(not MapSet.disjoint?(RuBEAM.Mutation.reassigned([&1]), again))) do
      nil -> n
      i -> assigned_once(i, sts)
    end
  end

  @kernel ~w(require require_relative load autoload puts p pp print warn raise abort exit sleep rand format sprintf lambda proc loop
             Integer Float String Array Hash Rational __dir__ __method__ block_given? catch throw at_exit trap srand)

  # a call to `self`, or to what it holds, is the builder's (`use`, `run`, `options`, `send`)
  defp same_outside?(%{"type" => "call_node", "receiver" => nil, "name" => name} = n, defs),
    do: (name in @kernel or name in defs) and same_outside?(Map.drop(n, ["receiver"]) |> Map.values(), defs)

  defp same_outside?(%{"type" => "self_node"}, _), do: false
  defp same_outside?(%{"type" => "instance_variable" <> _}, _), do: false
  defp same_outside?(%{"type" => t}, _) when t in ["class_node", "module_node"], do: true
  defp same_outside?(%{} = n, defs) when not is_struct(n), do: Enum.all?(n, fn {_, v} -> same_outside?(v, defs) end)
  defp same_outside?(l, defs) when is_list(l), do: Enum.all?(l, &same_outside?(&1, defs))
  defp same_outside?(_, _), do: true

  # A server that compiled its program keeps what compiling left: every module
  # loaded, the compiler's context, and allocator carriers half full of freed
  # literals, which can't go back to the system (715 MB against 199 for the
  # bench app). So with no program in the cache, the same command runs first
  # in a process of its own, which compiles, boots the app (compiling what it
  # evals), writes the cache and exits (RUBEAM_PREPARE, Server.serve); this one,
  # its process id unchanged, then loads the cache.
  # (A file that was edited meanwhile makes that entry an old one: once more, or this process would compile.)
  defp compile_apart(code, path, opts, again \\ true) do
    o = cache_opts(opts, {:src, Path.expand(path), code}, RuBEAM.Views.dirs(Path.expand(path), opts))

    with key when is_binary(key) <- o[:cache_key],
         nil <- System.get_env("RUBEAM_PREPARE"),
         false <- RuBEAM.Cache.ready?(key),
         script when is_list(script) <- escript() do
      IO.puts(:stderr, "rubeam serve: compiling in a process of its own")
      {_, status} = System.cmd(Path.expand(script), Process.get(:rubeam_argv, []), env: [{"RUBEAM_PREPARE", "1"}], into: IO.stream(:stdio, :line))
      if status == 0 and again and RuBEAM.Cache.stale?(key), do: compile_apart(code, path, opts, false), else: status
    else
      _ -> 0
    end
  end

  defp escript do
    :escript.script_name()
  rescue
    _ -> nil
  end

  defp serve_flags([f, p | rest], _port, host, acc) when f in ["-p", "--port"], do: serve_flags(rest, p, host, acc)
  defp serve_flags([f, h | rest], port, _host, acc) when f in ["-o", "--host"], do: serve_flags(rest, port, h, acc)
  defp serve_flags([x | rest], port, host, acc), do: serve_flags(rest, port, host, acc ++ [x])
  defp serve_flags([], port, host, acc), do: {port, host, acc}

  def run_file(path, opts \\ %{}) do
    views = RuBEAM.Views.dirs(path, opts)

    run(fn -> Process.put(:rubeam_views, views); path |> Parser.parse_file!() |> RuBEAM.Loader.expand(path, Map.get(opts, :load_path, [])) end, path,
      cache_opts(opts, {:file, Path.expand(path)}, views))
  end

  def run_source(code, label \\ "-e", opts \\ %{}) do
    base = Path.expand(label)
    views = RuBEAM.Views.dirs(base, opts)

    run(fn -> Process.put(:rubeam_views, views); code |> Parser.parse_string!(label) |> RuBEAM.Loader.expand(base, Map.get(opts, :load_path, [])) end, label,
      cache_opts(opts, {:src, base, code}, views))
  end

  # compiled runs only (--interp and --show-elixir need the source)
  # (the view directories and their templates' names are part of the key: a
  # template added or removed compiles again; edits are seen as a file's are)
  defp cache_opts(opts, entry, views) do
    key_entry = if views == [], do: entry, else: {entry, views, Enum.map(RuBEAM.Views.templates(views), &elem(&1, 0))}

    if Map.get(opts, :cache) && Map.get(opts, :mode, :auto) != :interp && !Map.get(opts, :show),
      do: Map.merge(opts, %{cache_key: RuBEAM.Cache.key(key_entry, Map.get(opts, :load_path, [])), cache_entry: entry}),
      else: opts
  end

  defp run(parse, label, opts) do
    RuBEAM.AtExit.reset()
    parse |> run_program(label, opts) |> RuBEAM.AtExit.run(&say_raised(&1, &2, label))
  end

  defp run_program(parse, label, opts) do
    mode = Map.get(opts, :mode, :auto)
    # $0: the script being run
    :persistent_term.put(:rubeam_program_name, label)
    RuBEAM.Fresh.reset()
    RuBEAM.Native.Thread.forget_lines()

    try do
      cached = opts[:cache_key] && RuBEAM.Timing.phase("load cached", fn -> RuBEAM.Cache.load(opts[:cache_key]) end)

      case cached do
        {:ok, main} ->
          run_main(main, opts)

        _ ->
          ast = RuBEAM.Timing.phase("parse + load + lower", parse)

          case mode do
            :interp -> Interpreter.run(ast)
            _ -> compiled(ast, label, opts)
          end
      end

      0
    rescue
      e in Parser.SyntaxError ->
        IO.puts(:stderr, e.message)
        1

      e in RuBEAM.Loader.Error ->
        IO.puts(:stderr, e.message)
        1

      e in Compiler.Unsupported ->
        IO.puts(:stderr, "#{label}: cannot compile: #{RuBEAM.Loader.locate_lines(e.message)}")
        1

      e ->
        say_raised(e, __STACKTRACE__, label)
        1
    catch
      :throw, {:rubeam_exit, code} ->
        code

      :throw, {:rubeam_break, _, _, _} ->
        IO.puts(:stderr, "#{label}: break from proc-closure (LocalJumpError)")
        1

      :throw, {:rubeam_next, _, _} ->
        IO.puts(:stderr, "#{label}: next used outside of a block or loop (SyntaxError)")
        1
    end
  end

  defp say_raised(e, stack, label) do
    exc = Interpreter.to_exception(e)
    IO.puts(:stderr, "#{RuBEAM.Loader.location(label, error_line(stack, label))}: #{RuBEAM.Values.exc_message(exc)} (#{exc.class})")

    if System.get_env("RUBEAM_DEBUG") && (System.get_env("RUBEAM_DEBUG") == "all" or not is_struct(e, RubyError)),
      do: IO.puts(:stderr, Exception.format(:error, e, stack))
  end

  defp compiled(ast, label, opts) do
    collect? = Compiler.collect?()
    Process.put(:rubeam_storing, opts[:cache_key] != nil and not collect?)

    case try_compile(ast, label, opts) do
      # (what doesn't compile was left out: it's neither run nor kept)
      {:ok, _} when collect? ->
        IO.puts(:stderr, "#{label}: not run: RUBEAM_DEBUG_MISSING lists what's missing")
        throw({:rubeam_exit, 1})

      {:ok, main} ->
        if opts[:cache_key], do: RuBEAM.Cache.store(opts[:cache_key], main, opts[:cache_entry]), else: Process.delete(:rubeam_beams)
        run_main(main, opts)

      {:fallback, reason} ->
        if Map.get(opts, :mode) == :compile, do: raise(Compiler.Unsupported, message: reason)

        if System.get_env("RUBEAM_VERBOSE"),
          do: IO.puts(:stderr, "rubeam: interpreting (compiler: #{RuBEAM.Loader.locate_lines(reason)})")

        Interpreter.run(ast)
    end
  end

  # what the boot compiled (module_eval) joins the cache entry, even when the
  # run then fails
  defp run_main(main, opts) do
    # (8 MB to start with: a big program spent half its time collecting garbage
    # from a heap that kept being shrunk to fit)
    Process.flag(:min_heap_size, 1_000_000)
    # $LOAD_PATH: what the program was compiled with
    :persistent_term.put(:rubeam_load_path, Enum.map(Map.get(opts, :load_path, []), &Path.expand/1))
    # (which program RuBEAM.Cache.compiled adds to)
    :persistent_term.put(:rubeam_cached_main, opts[:cache_key] && main)
    # (what compiling needed isn't kept while the program runs)
    :erlang.garbage_collect()
    RuBEAM.Timing.memory("loaded")
    # (a server is stopped by a signal, which nothing runs after: written every second)
    if f = System.get_env("RUBEAM_RECORD_USED"), do: Process.put(:rubeam_recorder, {spawn(fn -> Enum.each(Stream.interval(1000), fn _ -> RuBEAM.Cold.record(f) end) end), f})
    RuBEAM.Timing.phase("run", fn -> RuBEAM.Timing.profile(fn -> main.run() end) end)
  after
    RuBEAM.Timing.memory("done")
    # (where to: the program may have changed its ENV)
    with {pid, dir} <- Process.delete(:rubeam_recorder), do: (Process.exit(pid, :kill); RuBEAM.Cold.record(dir))
    if opts[:cache_key], do: (RuBEAM.Cache.store_evals(main); RuBEAM.Cache.done(main))
  end

  defp try_compile(ast, label, opts) do
    main = opts[:cache_key] && RuBEAM.Cache.main_module(opts[:cache_key])
    {main, quoted, diags} = Compiler.compile!(ast, label, main, opts[:show] == true)

    if opts[:show], do: IO.puts(:stderr, show(quoted))

    # Elixir's type checker also flags dead branches of generated code (fallback
    # paths, fast paths), so these are opt-in; signatures are checked at runtime.
    for d <- diags,
        System.get_env("RUBEAM_TYPE_WARNINGS"),
        d.severity == :warning,
        String.contains?(d.message, ["incompatible", "will never", "always"]) do
      IO.puts(:stderr, "#{label}: type warning: #{String.split(d.message, "\n") |> hd()}")
    end

    {:ok, main}
  rescue
    e in Compiler.Unsupported -> {:fallback, e.message}
  end

  # Operator methods (`rb_+`) print as invalid source, which the formatter rejects.
  defp show(quoted) do
    src = Macro.to_string(quoted)

    try do
      src |> Code.format_string!() |> IO.iodata_to_binary()
    rescue
      _ -> src
    end
  end

  # Line of the innermost compiled-program frame, else the interpreter's last line.
  defp error_line(stack, label) do
    Process.delete(:rubeam_err_line) ||
      Enum.find_value(stack, fn
      {_m, _f, _a, info} -> if to_string(info[:file]) == label, do: info[:line]
      _ -> nil
    end) || Process.get(:rubeam_line, "?")
  end
end
