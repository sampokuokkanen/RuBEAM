defmodule RuBEAM.CacheTest do
  # (sets RUBEAM_CACHE_DIR, which is the whole VM's)
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO

  setup do
    dir = Path.join(System.tmp_dir!(), "rubeam_cache_test_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    prev = System.get_env("RUBEAM_CACHE_DIR")
    System.put_env("RUBEAM_CACHE_DIR", Path.join(dir, "cache"))

    on_exit(fn ->
      if prev, do: System.put_env("RUBEAM_CACHE_DIR", prev), else: System.delete_env("RUBEAM_CACHE_DIR")
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  # what's run, and the entry it left
  defp run(dir) do
    out = capture_io(fn -> RuBEAM.CLI.run_file(Path.join(dir, "main.rb"), %{mode: :compile, load_path: [dir], cache: true}) end)
    {out, dir |> last() |> entry()}
  end

  # an entry with its modules' code (`beams`), as its directory has it
  defp entry(path) do
    e = path |> File.read!() |> :erlang.binary_to_term()
    d = Path.join(Path.dirname(path), e.dir)
    read = fn mods -> for {m, f} <- mods, do: {m, d |> Path.join(f) |> File.read!() |> :zlib.gunzip()} end
    e |> Map.put(:beams, read.(e.mods)) |> Map.put(:evals, Map.new(e.evals, fn {k, ev} -> {k, Map.put(ev, :beams, read.(ev.mods))} end)) |> Map.put(:path, d)
  end

  defp code_dirs(dir), do: Path.wildcard(Path.join([dir, "cache", "*.d"]))

  defp entries(dir), do: Path.wildcard(Path.join([dir, "cache", "*.cache"]))
  defp last(dir), do: Enum.find(entries(dir), &String.ends_with?(&1, RuBEAM.Cache.key({:file, Path.join(dir, "main.rb")}, [dir]) <> ".cache"))

  # as if by another build of RuBEAM
  defp as_build(id, fun) do
    key = RuBEAM.Cache.key("", [])
    was = :persistent_term.get(:rubeam_build_id)
    :persistent_term.put(:rubeam_build_id, id)
    assert RuBEAM.Cache.key("", []) != key

    try do
      fun.()
    after
      :persistent_term.put(:rubeam_build_id, was)
    end
  end

  defp units(entry), do: MapSet.new(entry.units, &elem(&1, 0))

  test "a file chosen by the environment: another value isn't answered with the program made for the first", %{dir: dir} do
    File.write!(Path.join(dir, "main.rb"), ~s|require_relative ENV["RUBEAM_TEST_FILE"] == "a" ? "a" : "b"\n|)
    for f <- ["a", "b"], do: File.write!(Path.join(dir, f <> ".rb"), "puts :#{f}\n")
    on_exit(fn -> System.delete_env("RUBEAM_TEST_FILE") end)

    for v <- ["b", "a", "a", "c"] do
      System.put_env("RUBEAM_TEST_FILE", v)
      assert {v, elem(run(dir), 0)} == {v, if(v == "a", do: "a\n", else: "b\n")}
    end
  end

  test "a source is in the entry as it was read", %{dir: dir} do
    [a, b, c] = for n <- ~w(a b c), do: Path.join(dir, n <> ".rb")
    for p <- [a, b, c], do: File.write!(p, "puts 1\n")
    assert {:ok, "puts 1\n"} = RuBEAM.Cache.read_source(a)
    for p <- [a, b], do: RuBEAM.Cache.read_source!(p)
    File.write!(a, "puts 2\n")
    File.rm!(b)
    old = :erlang.md5("puts 1\n")
    assert RuBEAM.Cache.as_read([a, b, c, "(eval)"]) == %{a => old, b => old, c => old}
    RuBEAM.Cache.read_source!(a)
    File.write!(a, "puts 3\n")
    RuBEAM.Cache.read_source!(a)
    assert RuBEAM.Cache.as_read([a]) == %{a => :changed}
  end

  test "a file edited, or whose directory was replaced, while the program compiled: the next run compiles it", %{dir: dir} do
    for d <- ~w(lib new), do: File.mkdir_p!(Path.join(dir, d))
    a = Path.join(dir, "lib/a.rb")
    File.write!(Path.join(dir, "main.rb"), "require_relative \"lib/a\"\nputs A.x\n" <> Enum.map_join(1..60, "\n", &"class B#{&1}\n  def x(y) = y + #{&1}\nend"))
    File.write!(a, "module A\n  def self.x = :old\nend\n")
    File.write!(Path.join(dir, "new/a.rb"), "module A\n  def self.x = :new\nend\n")

    first = Task.async(fn -> dir |> run() |> elem(0) end)
    wait_read(first.pid, a)
    # (stopped, and not yet done: the entry hasn't been stored)
    :erlang.suspend_process(first.pid)
    wait_read(first.pid, a)
    File.rename!(Path.join(dir, "lib"), Path.join(dir, "old"))
    File.rename!(Path.join(dir, "new"), Path.join(dir, "lib"))
    :erlang.resume_process(first.pid)
    assert Task.await(first, 60_000) == "old\n"
    assert fresh_run(dir) == "new\n"
    assert fresh_run(dir) == "new\n"
  end

  defp wait_read(pid, path) do
    read = with {:dictionary, d} <- Process.info(pid, :dictionary), do: List.keyfind(d, {RuBEAM.Cache, :read}, 0)

    unless match?({_, %{^path => _}}, read) do
      if Process.alive?(pid), do: (Process.sleep(1); wait_read(pid, path)), else: flunk("#{path} wasn't read")
    end
  end

  # puts another A in the entry than its source's: what a run that uses it answers
  defp swap_a(dir, src) do
    path = last(dir)
    was = File.read!(Path.join(dir, "a.rb"))
    e = entry(path)
    cache = System.get_env("RUBEAM_CACHE_DIR")
    System.put_env("RUBEAM_CACHE_DIR", Path.join(dir, "elsewhere"))
    File.rm_rf!(Path.join(dir, "elsewhere"))
    write(dir, %{"a.rb" => src})
    capture_io(fn -> RuBEAM.CLI.run_file(Path.join(dir, "main.rb"), %{mode: :compile, load_path: [dir], cache: true}) end)
    [other] = Path.wildcard(Path.join([dir, "elsewhere", "*.cache"]))
    System.put_env("RUBEAM_CACHE_DIR", cache)
    write(dir, %{"a.rb" => was})
    {m, file} = Enum.find(e.mods, fn {m, _} -> String.ends_with?(Atom.to_string(m), ".C_A") end)
    {_, a} = Enum.find(entry(other).beams, &(elem(&1, 0) == m))
    File.write!(Path.join(e.path, file), :zlib.gzip(a))
  end

  @a """
  class A
    def find(b, x)
      b.walk([1, 2, 3]) { |i| return i * 10 if i == x }
      :none
    end

    def pair(h)
      [h].map { |(a, b), c| [a, b, c] }.first
    end
  end
  """

  @b """
  class B
    def walk(xs)
      xs.each { |x| return :stopped if x == 3; yield x }
      :walked
    end
  end
  """

  @main """
  require "a"
  require "b"
  p A.new.find(B.new, 2), A.new.find(B.new, 3), A.new.pair([[1, 2], 3])
  """

  defp write(dir, files), do: for({n, src} <- files, do: File.write!(Path.join(dir, n), src))

  test "after an edit, only the classes whose code changed are compiled", %{dir: dir} do
    write(dir, %{"main.rb" => @main, "a.rb" => @a, "b.rb" => @b})
    {out, first} = run(dir)
    assert out == "20\n:none\n[1, 2, 3]\n"

    # (a line more, a temporary more and a block more: nothing of A's or main's)
    write(dir, %{"b.rb" => "# B\n" <> String.replace(@b, ":walked", "[[[1, 2], 3]].each { |(q, r), s| return q + r + s }")})
    {out, second} = run(dir)
    assert out == "20\n:none\n[1, 2, 3]\n"
    assert MapSet.size(units(first)) == 3
    assert MapSet.size(MapSet.intersection(units(first), units(second))) == 2

    # what's reused is what compiling from scratch gives
    File.rm_rf!(Path.join(dir, "cache"))
    {_, clean} = run(dir)
    assert Map.new(clean.beams) == Map.new(second.beams)
  end

  test "another build of RuBEAM takes the classes whose code is the same", %{dir: dir} do
    write(dir, %{"main.rb" => "require \"a\"\np A.new.pair([[1, 2], 3])\n", "a.rb" => @a})
    {_, first} = run(dir)
    as_build("other", fn ->
      {_, second} = run(dir)
      assert length(entries(dir)) == 2
      assert units(first) == units(second)
      assert Map.new(first.beams) == Map.new(second.beams)
    end)

    # the class is theirs, not one compiled again
    swap_a(dir, String.replace(@a, "[a, b, c]", "77"))
    as_build("other", fn -> swap_a(dir, String.replace(@a, "[a, b, c]", "77")) end)

    as_build("third", fn ->
      {out, _} = run(dir)
      assert out == "77\n"
      # (of the program's entries, the last two builds')
      assert length(entries(dir)) == 2
    end)
  end

  test "a class isn't taken when what Elixir expands in it has changed", %{dir: dir} do
    write(dir, %{"main.rb" => "require \"a\"\np A.new.pair([[1, 2], 3])\n", "a.rb" => @a})
    {out, first} = run(dir)
    swap_a(dir, String.replace(@a, "[a, b, c]", "77"))
    was = :persistent_term.get(:rubeam_expanded)
    :persistent_term.put(:rubeam_expanded, "another struct")
    on_exit(fn -> :persistent_term.put(:rubeam_expanded, was) end)

    as_build("other", fn ->
      {again, second} = run(dir)
      assert again == out
      assert MapSet.disjoint?(units(first), units(second))
    end)
  end

  test "another build takes what the boot compiled", %{dir: dir} do
    write(dir, %{"main.rb" => "class A\n  def base = 40\nend\nA.class_eval(\"def more = base + 2\")\np A.new.more\n"})
    assert {"42\n", first} = run(dir)
    [%{unit: unit, beams: beams}] = Map.values(first.evals)
    # (another build is another VM: it hasn't run the string)
    :persistent_term.erase(:rubeam_eval_run)

    as_build("other", fn ->
      assert {"42\n", second} = run(dir)
      assert RuBEAM.Cache.eval_unit(second.main, unit) == beams
      assert Enum.map(Map.values(second.evals), & &1.beams) == Enum.map(Map.values(first.evals), & &1.beams)
    end)
  end

  test "a changed program takes what the boot compiled, change after change", %{dir: dir} do
    src = &"class A\n  def base = 40\nend\nA.class_eval(\"def more = base + 2\")\np A.new.more + #{&1}\n"
    write(dir, %{"main.rb" => src.(0)})
    assert {"42\n", first} = run(dir)
    [%{unit: unit, beams: beams}] = Map.values(first.evals)

    # (the entry before is there until the boot has read from it)
    for n <- 1..3 do
      :persistent_term.erase(:rubeam_eval_run)
      write(dir, %{"main.rb" => src.(n)})
      out = "#{42 + n}\n"
      assert {^out, again} = run(dir)
      assert RuBEAM.Cache.eval_unit(again.main, unit) == beams
    end
  end

  test "RUBEAM_SHIMS: the shims there, noticed when edited", %{dir: dir} do
    shims = Path.join(dir, "shims")
    forget = fn -> for k <- [{RuBEAM.Native, :all}, :rubeam_build_id], do: :persistent_term.erase(k) end
    on_exit(fn -> System.delete_env("RUBEAM_SHIMS"); forget.() end)
    write(dir, %{"main.rb" => "require \"my_shim\"\np MyShim.x\n"})
    File.cp_r!(Path.expand("../shims", __DIR__), shims)
    built_in = RuBEAM.Cache.key("", [])

    # the build's own, copied: the same build
    System.put_env("RUBEAM_SHIMS", shims)
    forget.()
    assert RuBEAM.Cache.key("", []) == built_in

    for x <- [1, 2] do
      write(shims, %{"my_shim.rb" => "module MyShim\n  def self.x = #{x}\nend\n"})
      forget.()
      assert {out, _} = run(dir)
      assert out == "#{x}\n"
    end
  end

  test "a program that changed a core class leaves the build what it was" do
    forget = fn -> :persistent_term.erase(:rubeam_build_id) end
    on_exit(forget)
    forget.()
    key = RuBEAM.Cache.key("", [])
    RuBEAM.CoreChanged.mark(:"a program of cache_test #{System.unique_integer()}")
    forget.()
    assert RuBEAM.Cache.key("", []) == key
  end

  test "an edit is run, not the old class", %{dir: dir} do
    write(dir, %{"main.rb" => @main, "a.rb" => @a, "b.rb" => @b})
    run(dir)
    write(dir, %{"a.rb" => String.replace(@a, "i * 10", "i * 100")})
    assert {"200\n:none\n[1, 2, 3]\n", _} = run(dir)
  end

  test "a changed calling convention reaches the classes that call the method", %{dir: dir} do
    write(dir, %{
      "main.rb" => "require \"a\"\nrequire \"b\"\nb = B.new\np A.new.go(b), A.new.go(b)\n",
      "a.rb" => "class A\n  def go(b)\n    b.bump\n    b.bump\n  end\nend\n",
      "b.rb" => "class B\n  def initialize = @n = 0\n  def bump = @n + 1\nend\n"
    })

    assert {"1\n1\n", _} = run(dir)
    write(dir, %{"b.rb" => "class B\n  def initialize = @n = 0\n  def bump = @n += 1\nend\n"})
    {out, entry} = run(dir)
    File.rm_rf!(Path.join(dir, "cache"))
    {clean_out, clean} = run(dir)
    assert out == clean_out
    assert out != "1\n1\n"
    assert Map.new(entry.beams) == Map.new(clean.beams)
  end

  # the compile context, as a run that loaded the program from the cache has it
  defp forget(entry) do
    for k <- [:rubeam_ctx, :rubeam_ctx_packed, :rubeam_own_methods], do: :persistent_term.erase({k, entry.main})
  end

  defp unpacked?(entry), do: :persistent_term.get({:rubeam_ctx, entry.main}, nil) != nil

  test "a cached run unpacks the compile context only to compile", %{dir: dir} do
    src = fn body -> "class A\n  def base = 40\nend\nA.class_eval(\"def more = #{body}\")\np A.new.more\n" end
    write(dir, %{"main.rb" => src.("base + ENV.fetch('RUBEAM_T', '2').to_i")})
    assert {"42\n", entry} = run(dir)
    assert map_size(entry.evals) == 1
    forget(entry)
    assert {"42\n", _} = run(dir)
    refute unpacked?(entry)

    # (nothing to compile is remembered as well)
    write(dir, %{"main.rb" => "class A\n  def base = 40\nend\nA.class_eval(\"private\")\np A.new.base\n"})
    assert {"40\n", entry} = run(dir)
    forget(entry)
    assert {"40\n", _} = run(dir)
    refute unpacked?(entry)

    # (a text the entry doesn't have: compiled against the context)
    write(dir, %{"main.rb" => "class A\n  def base = 40\nend\nA.class_eval(ENV.fetch('RUBEAM_T', 'def more = base'))\np A.new.more\n"})
    assert {"40\n", entry} = run(dir)
    forget(entry)
    System.put_env("RUBEAM_T", "def more = base + 3")
    on_exit(fn -> System.delete_env("RUBEAM_T") end)
    assert {"43\n", _} = run(dir)
    assert unpacked?(entry)
  end

  test "a cached run still refuses a method over an inherited compiled one", %{dir: dir} do
    write(dir, %{"main.rb" => "class A\n  def x = 1\nend\nclass B < A; end\nbegin\n  B.define_method(:x) { 2 }\nrescue NotImplementedError => e\n  puts e.message[0, 25]\nend\n"})
    {out, entry} = run(dir)
    assert out == "B#x is defined at run time\n" |> String.slice(0, 25) |> Kernel.<>("\n")
    forget(entry)
    assert {^out, _} = run(dir)
    refute unpacked?(entry)
  end

  test "a string eval'd in several processes of one run is compiled once", %{dir: dir} do
    write(dir, %{"main.rb" => "class A\nend\n3.times { Thread.new { A.class_eval(\"def x = 7\"); A.new.x }.value }\np A.new.x\n"})
    System.put_env("RUBEAM_DEBUG_EVAL", "1")

    try do
      err = capture_io(:stderr, fn -> assert {"7\n", _} = run(dir) end)
      assert length(Regex.scan(~r/^\[eval\]/m, err)) == 1
    after
      System.delete_env("RUBEAM_DEBUG_EVAL")
    end
  end

  test "a route set's module is kept", %{dir: dir} do
    write(dir, %{"main.rb" => "p 1\n"})
    {_, entry} = run(dir)
    routes = [[["GET"], [["/"], ["lit", "cache_test"]], true]]
    mod = RuBEAM.Native.Routes.compile(routes)
    RuBEAM.Cache.store_evals(entry.main)
    {_, entry} = run(dir)
    assert [{^mod, _}] = Enum.flat_map(Map.values(entry.evals), & &1.beams)
    :code.purge(mod)
    :code.delete(mod)
    refute :erlang.module_loaded(mod)
    run(dir)
    assert RuBEAM.Native.Routes.compile(routes) == mod
    assert RuBEAM.Native.Routes.find(mod, "GET", "/cache_test", 0) == [0, []]
  end

  test "what a server compiles once it has started is kept", %{dir: dir} do
    write(dir, %{"main.rb" => "p 1\n"})
    {_, entry} = run(dir)
    pid = RuBEAM.Cache.store_served(entry.main, 20)
    mod = RuBEAM.Native.Routes.compile([[["GET"], [["/"], ["lit", "served_test"]], true]])
    evals = fn -> dir |> last() |> entry() |> Map.fetch!(:evals) |> Map.values() end
    Enum.any?(1..100, fn _ -> Process.sleep(20); evals.() != [] end)
    Process.exit(pid, :kill)
    assert [%{mods: [{^mod, _}]}] = evals.()
  end

  test "a server lets go of the compile context, and reads it again for a later compile", %{dir: dir} do
    write(dir, %{"main.rb" => "class Kept\n  def a = 1\nend\nKept.class_eval \"def b = a + 1\"\np Kept.new.b\n"})
    {out, entry} = run(dir)
    assert out == "2\n"
    ctx = fn -> :persistent_term.get({:rubeam_ctx, entry.main}, nil) end
    kept = ctx.()
    assert is_map_key(kept.classes, "Kept")
    pid = RuBEAM.Cache.store_served(entry.main, 20)
    assert Enum.any?(1..100, fn _ -> Process.sleep(20); ctx.() == nil end)
    assert RuBEAM.Cache.ctx(entry.main) == kept
    Process.exit(pid, :kill)
  end

  test "the compile context stays while something is compiled with it", %{dir: dir} do
    write(dir, %{"main.rb" => "class Used\n  def a = 1\nend\nUsed.class_eval \"def b = a + 1\"\np Used.new.b\n"})
    {_, entry} = run(dir)
    gone? = fn -> :persistent_term.get({:rubeam_ctx, entry.main}, nil) == nil end
    me = self()

    compiling =
      for _ <- 1..2 do
        spawn(fn -> RuBEAM.Cache.with_ctx(entry.main, fn ctx -> (send(me, {:has, is_map_key(ctx.classes, "Used")}); receive do: (:done -> :ok)) end) end)
      end

    for _ <- compiling, do: assert_receive({:has, true}, 5000)
    pid = RuBEAM.Cache.store_served(entry.main, 10)
    Process.sleep(300)
    refute gone?.()
    # one ends, the other is killed as it compiles
    send(hd(compiling), :done)
    Process.sleep(200)
    refute gone?.()
    # (and a thread that has compiled lives on)
    thread = spawn(fn -> (RuBEAM.Cache.with_ctx(entry.main, &is_map/1); send(me, :compiled); receive do: (:done -> :ok)) end)
    assert_receive :compiled, 5000
    Process.exit(List.last(compiling), :kill)
    assert Enum.any?(1..100, fn _ -> Process.sleep(20); gone?.() end)
    assert Process.alive?(thread)
    send(thread, :done)

    # a request that has compiled, and goes on: it would be killed
    limit = [max_heap_size: %{size: 1_000_000, kill: true, error_logger: false}]
    {request, _} = :erlang.spawn_opt(fn -> (RuBEAM.Cache.with_ctx(entry.main, &is_map/1); send(me, :compiled); receive do: (:done -> :ok)) end, [:monitor | limit])
    assert_receive :compiled, 5000
    Process.sleep(300)
    refute gone?.()
    send(request, :done)
    assert Enum.any?(1..100, fn _ -> Process.sleep(20); gone?.() end)
    assert_receive {:DOWN, _, :process, ^request, :normal}
    Process.exit(pid, :kill)
  end

  # as another VM: none of the program's modules loaded
  defp unload(entry) do
    for {m, _} <- entry.mods, do: (:code.purge(m); :code.delete(m); :code.purge(m))
  end

  defp loaded(entry), do: for({m, _} <- entry.mods, :erlang.module_loaded(m), do: m |> Atom.to_string() |> String.split(".") |> List.last())

  @lazy %{
    "main.rb" => """
    class Animal
      def ==(o) = o.is_a?(Animal)
    end
    class Never
      def x = 1
    end
    class Dog < Animal
      def name = "rex"
    end
    p Dog.new.name, Dog.new == Dog.new
    """
  }

  # (each run in a process of its own, as a process keeps what it found)
  defp fresh_run(dir), do: Task.async(fn -> dir |> run() |> elem(0) end) |> Task.await(60_000)

  defp install(dir, version) do
    lib = Path.join([dir, "gemhome", "gems", "extra-#{version}", "lib"])
    File.mkdir_p!(lib)
    File.write!(Path.join(lib, "extra.rb"), "module Extra\n  def self.version = \"#{version}\"\nend\n")
  end

  # (`gemfile`: nil for a program without a Gemfile.lock, also in CI, which has one for all the tests)
  defp with_gems(dir, gemfile, fun) do
    was = :persistent_term.get(:rubeam_gem_dirs, nil)
    bundle = System.get_env("BUNDLE_GEMFILE")
    :persistent_term.put(:rubeam_gem_dirs, [Path.join(dir, "gemhome")])
    if gemfile, do: System.put_env("BUNDLE_GEMFILE", gemfile), else: System.delete_env("BUNDLE_GEMFILE")

    try do
      fun.()
    after
      if was, do: :persistent_term.put(:rubeam_gem_dirs, was), else: :persistent_term.erase(:rubeam_gem_dirs)
      if bundle, do: System.put_env("BUNDLE_GEMFILE", bundle), else: System.delete_env("BUNDLE_GEMFILE")
    end
  end

  @optional """
  begin
    require "extra"
    puts Extra.version
  rescue LoadError
    puts "without"
  end
  """

  test "a gem installed since, or a newer one, compiles the program again", %{dir: dir} do
    File.write!(Path.join(dir, "main.rb"), @optional)

    with_gems(dir, nil, fn ->
      key = RuBEAM.Cache.key({:file, Path.join(dir, "main.rb")}, [dir])
      assert fresh_run(dir) == "without\n"
      assert RuBEAM.Cache.ready?(key)
      install(dir, "1.0")
      refute RuBEAM.Cache.ready?(key)
      assert fresh_run(dir) == "1.0\n"
      assert RuBEAM.Cache.ready?(key)
      install(dir, "1.1")
      assert fresh_run(dir) == "1.1\n"
      assert RuBEAM.Cache.ready?(key)
    end)
  end

  test "with a Gemfile.lock, only a gem of the lock's that was missing does", %{dir: dir} do
    File.write!(Path.join(dir, "main.rb"), @optional)
    File.write!(Path.join(dir, "Gemfile"), "gem \"extra\"\n")
    File.write!(Path.join(dir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    extra (1.0)\n\nDEPENDENCIES\n  extra\n")

    with_gems(dir, Path.join(dir, "Gemfile"), fn ->
      key = RuBEAM.Cache.key({:file, Path.join(dir, "main.rb")}, [dir])
      assert fresh_run(dir) == "without\n"
      install(dir, "1.0")
      assert fresh_run(dir) == "1.0\n"
      install(dir, "1.1")
      assert RuBEAM.Cache.ready?(key)
      assert fresh_run(dir) == "1.0\n"
    end)
  end

  test "a cached run loads a class when it's first called", %{dir: dir} do
    write(dir, @lazy)
    {out, entry} = run(dir)
    unload(entry)
    assert {^out, _} = run(dir)
    assert "C_Dog" in loaded(entry)
    refute "C_Never" in loaded(entry)

    unload(entry)
    System.put_env("RUBEAM_EAGER_LOAD", "1")
    on_exit(fn -> System.delete_env("RUBEAM_EAGER_LOAD") end)
    assert {^out, _} = run(dir)
    assert "C_Never" in loaded(entry)
  end

  test "classes whose names differ in case only", %{dir: dir} do
    write(dir, %{"main.rb" => "class Json\n  def x = 1\nend\nclass JSon\n  def x = 2\nend\nclass JsoN\n  def x = 3\nend\np Json.new.x, JSon.new.x, JsoN.new.x\n"})
    {"1\n2\n3\n", entry} = run(dir)
    unload(entry)
    assert {"1\n2\n3\n", _} = run(dir)
    files = Enum.map(entry.mods, &String.downcase(elem(&1, 1)))
    assert files == Enum.uniq(files)
  end

  test "a directory is kept while a process runs from it, and an entry without its files is compiled again", %{dir: dir} do
    write(dir, @lazy)
    {out, first} = run(dir)
    host = :erlang.md5(elem(:inet.gethostname(), 1)) |> Base.encode16(case: :lower) |> binary_part(0, 12)
    # (a process that lives, then one that doesn't)
    port = Port.open({:spawn_executable, "/bin/sleep"}, args: ["60"])
    {:os_pid, pid} = Port.info(port, :os_pid)
    File.write!(Path.join([first.path, "running", "#{host}.#{pid}"]), "")

    write(dir, %{"main.rb" => @lazy["main.rb"] <> "p 1\n"})
    {_, second} = run(dir)
    assert Enum.sort(code_dirs(dir)) == Enum.sort([first.path, second.path])

    System.cmd("kill", ["#{pid}"])
    Process.sleep(200)
    write(dir, %{"main.rb" => @lazy["main.rb"] <> "p 2\n"})
    {_, third} = run(dir)
    assert code_dirs(dir) == [third.path]

    unload(third)
    File.rm_rf!(third.path)
    assert {again, _} = run(dir)
    assert again == out <> "2\n"
  end

  # (another program's cleanup, a full disk: the write fails in a task of its own)
  test "a program whose directory disappears as it's written runs all the same", %{dir: dir} do
    File.write!(Path.join(dir, "main.rb"), Enum.map_join(1..60, "\n", &"class K#{&1}; def x = #{&1}; end") <> "\nputs K60.new.x")
    deleter = spawn(fn -> delete_dirs(dir) end)
    out = fn -> capture_io(fn -> RuBEAM.CLI.run_file(Path.join(dir, "main.rb"), %{mode: :compile, load_path: [dir], cache: true}) end) end
    assert out.() == "60\n"
    Process.exit(deleter, :kill)
    assert out.() == "60\n"
    assert {"60\n", %{mods: [_ | _]}} = run(dir)
  end

  defp delete_dirs(dir) do
    for d <- code_dirs(dir), do: File.rm_rf(d)
    delete_dirs(dir)
  end

  test "ids: by line, and by class" do
    RuBEAM.Fresh.reset()
    assert [RuBEAM.Fresh.id(7), RuBEAM.Fresh.id(7), RuBEAM.Fresh.id(8)] == ["7x0", "7x1", "8x0"]
    [a, a2, b] = for unit <- ["A", "A", "B"], do: RuBEAM.Fresh.scoped(unit, fn -> RuBEAM.Fresh.id() end)
    assert a == a2 and a != b
  end

  test "a file added to a folder the program requires compiles it again", %{dir: dir} do
    # (a process of its own each: the loader remembers which files there are)
    fresh = fn -> fn -> run(dir) end |> Task.async() |> Task.await(:infinity) end
    File.mkdir_p!(Path.join(dir, "ext"))
    File.write!(Path.join(dir, "ext/a.rb"), ~s(puts "a"\n))
    File.write!(Path.join(dir, "main.rb"), ~S[Dir.glob("#{__dir__}/ext/*.rb") { |f| require f }] <> "\n")
    assert {"a\n", _} = fresh.()

    File.write!(Path.join(dir, "ext/b.rb"), ~s(puts "b"\n))
    assert {"a\nb\n", _} = fresh.()
  end
end
