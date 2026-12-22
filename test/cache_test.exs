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
    [entry] = Path.wildcard(Path.join([dir, "cache", "*.cache"]))
    {out, entry |> File.read!() |> :erlang.binary_to_term()}
  end

  defp units(entry), do: MapSet.new(entry.units, &elem(&1, 0))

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

  test "ids: by line, and by class" do
    Corundum.Fresh.reset()
    assert [Corundum.Fresh.id(7), Corundum.Fresh.id(7), Corundum.Fresh.id(8)] == ["7x0", "7x1", "8x0"]
    [a, a2, b] = for unit <- ["A", "A", "B"], do: Corundum.Fresh.scoped(unit, fn -> Corundum.Fresh.id() end)
    assert a == a2 and a != b
  end
end
