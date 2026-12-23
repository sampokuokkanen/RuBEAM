defmodule Corundum.CacheTest do
  # (sets CORUNDUM_CACHE_DIR, which is the whole VM's)
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO

  setup do
    dir = Path.join(System.tmp_dir!(), "corundum_cache_test_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    prev = System.get_env("CORUNDUM_CACHE_DIR")
    System.put_env("CORUNDUM_CACHE_DIR", Path.join(dir, "cache"))

    on_exit(fn ->
      if prev, do: System.put_env("CORUNDUM_CACHE_DIR", prev), else: System.delete_env("CORUNDUM_CACHE_DIR")
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  # what's run, and the entry it left
  defp run(dir) do
    out = capture_io(fn -> Corundum.CLI.run_file(Path.join(dir, "main.rb"), %{mode: :compile, load_path: [dir], cache: true}) end)
    {out, dir |> last() |> File.read!() |> :erlang.binary_to_term()}
  end

  defp entries(dir), do: Path.wildcard(Path.join([dir, "cache", "*.cache"]))
  defp last(dir), do: Enum.find(entries(dir), &String.ends_with?(&1, Corundum.Cache.key({:file, Path.join(dir, "main.rb")}, [dir]) <> ".cache"))

  # as if by another build of Corundum
  defp as_build(id, fun) do
    key = Corundum.Cache.key("", [])
    was = :persistent_term.get(:corundum_build_id)
    :persistent_term.put(:corundum_build_id, id)
    assert Corundum.Cache.key("", []) != key

    try do
      fun.()
    after
      :persistent_term.put(:corundum_build_id, was)
    end
  end

  defp units(entry), do: MapSet.new(entry.units, &elem(&1, 0))

  # puts another A in the entry than its source's: what a run that uses it answers
  defp swap_a(dir, src) do
    path = last(dir)
    was = File.read!(Path.join(dir, "a.rb"))
    e = path |> File.read!() |> :erlang.binary_to_term()
    cache = System.get_env("CORUNDUM_CACHE_DIR")
    System.put_env("CORUNDUM_CACHE_DIR", Path.join(dir, "elsewhere"))
    File.rm_rf!(Path.join(dir, "elsewhere"))
    write(dir, %{"a.rb" => src})
    capture_io(fn -> Corundum.CLI.run_file(Path.join(dir, "main.rb"), %{mode: :compile, load_path: [dir], cache: true}) end)
    [other] = Path.wildcard(Path.join([dir, "elsewhere", "*.cache"]))
    System.put_env("CORUNDUM_CACHE_DIR", cache)
    write(dir, %{"a.rb" => was})
    a? = fn {m, _} -> String.ends_with?(Atom.to_string(m), ".C_A") end
    a = other |> File.read!() |> :erlang.binary_to_term() |> Map.fetch!(:beams) |> Enum.find(a?)
    File.write!(path, :erlang.term_to_binary(%{e | beams: Enum.map(e.beams, &if(a?.(&1), do: a, else: &1))}))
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

  test "another build of Corundum takes the classes whose code is the same", %{dir: dir} do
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
    was = :persistent_term.get(:corundum_expanded)
    :persistent_term.put(:corundum_expanded, "another struct")
    on_exit(fn -> :persistent_term.put(:corundum_expanded, was) end)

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
    :persistent_term.erase(:corundum_eval_run)

    as_build("other", fn ->
      assert {"42\n", second} = run(dir)
      assert Corundum.Cache.eval_unit(second.main, unit) == beams
      assert Map.values(second.evals) == Map.values(first.evals)
    end)
  end

  test "CORUNDUM_SHIMS: the shims there, noticed when edited", %{dir: dir} do
    shims = Path.join(dir, "shims")
    forget = fn -> for k <- [{Corundum.Native, :all}, :corundum_build_id], do: :persistent_term.erase(k) end
    on_exit(fn -> System.delete_env("CORUNDUM_SHIMS"); forget.() end)
    write(dir, %{"main.rb" => "require \"my_shim\"\np MyShim.x\n"})
    File.cp_r!(Path.expand("../shims", __DIR__), shims)
    built_in = Corundum.Cache.key("", [])

    # the build's own, copied: the same build
    System.put_env("CORUNDUM_SHIMS", shims)
    forget.()
    assert Corundum.Cache.key("", []) == built_in

    for x <- [1, 2] do
      write(shims, %{"my_shim.rb" => "module MyShim\n  def self.x = #{x}\nend\n"})
      forget.()
      assert {out, _} = run(dir)
      assert out == "#{x}\n"
    end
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
    for k <- [:corundum_ctx, :corundum_ctx_packed, :corundum_own_methods], do: :persistent_term.erase({k, entry.main})
  end

  defp unpacked?(entry), do: :persistent_term.get({:corundum_ctx, entry.main}, nil) != nil

  test "a cached run unpacks the compile context only to compile", %{dir: dir} do
    src = fn body -> "class A\n  def base = 40\nend\nA.class_eval(\"def more = #{body}\")\np A.new.more\n" end
    write(dir, %{"main.rb" => src.("base + ENV.fetch('CORUNDUM_T', '2').to_i")})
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
    write(dir, %{"main.rb" => "class A\n  def base = 40\nend\nA.class_eval(ENV.fetch('CORUNDUM_T', 'def more = base'))\np A.new.more\n"})
    assert {"40\n", entry} = run(dir)
    forget(entry)
    System.put_env("CORUNDUM_T", "def more = base + 3")
    on_exit(fn -> System.delete_env("CORUNDUM_T") end)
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
    System.put_env("CORUNDUM_DEBUG_EVAL", "1")

    try do
      err = capture_io(:stderr, fn -> assert {"7\n", _} = run(dir) end)
      assert length(Regex.scan(~r/^\[eval\]/m, err)) == 1
    after
      System.delete_env("CORUNDUM_DEBUG_EVAL")
    end
  end

  test "a route set's module is kept", %{dir: dir} do
    write(dir, %{"main.rb" => "p 1\n"})
    {_, entry} = run(dir)
    routes = [[["GET"], [["/"], ["lit", "cache_test"]], true]]
    mod = Corundum.Native.Routes.compile(routes)
    Corundum.Cache.store_evals(entry.main)
    {_, entry} = run(dir)
    assert [{^mod, _}] = Enum.flat_map(Map.values(entry.evals), & &1.beams)
    :code.purge(mod)
    :code.delete(mod)
    refute :erlang.module_loaded(mod)
    run(dir)
    assert :erlang.module_loaded(mod)
    assert Corundum.Native.Routes.find(mod, "GET", "/cache_test", 0) == [0, []]
  end

  test "ids: by line, and by class" do
    Corundum.Fresh.reset()
    assert [Corundum.Fresh.id(7), Corundum.Fresh.id(7), Corundum.Fresh.id(8)] == ["7x0", "7x1", "8x0"]
    [a, a2, b] = for unit <- ["A", "A", "B"], do: Corundum.Fresh.scoped(unit, fn -> Corundum.Fresh.id() end)
    assert a == a2 and a != b
  end
end
