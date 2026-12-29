defmodule RuBEAM.QuickCompileTest do
  # (sets RUBEAM_QUICK_COMPILE and RUBEAM_CACHE_DIR, which are the whole VM's)
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO

  @main "test/fixtures/library_calls.rb"
  @library Path.expand("test/fixtures/library_calls")

  setup do
    dir = Path.join(System.tmp_dir!(), "rubeam_quick_#{System.unique_integer([:positive])}")
    was = for v <- ["RUBEAM_QUICK_COMPILE", "RUBEAM_CACHE_DIR"], do: {v, System.get_env(v)}
    System.put_env(%{"RUBEAM_QUICK_COMPILE" => "1", "RUBEAM_CACHE_DIR" => dir})

    on_exit(fn ->
      for {v, x} <- was, do: if(x, do: System.put_env(v, x), else: System.delete_env(v))
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  # The same program as in RuBEAMTest, there without a library: its file is on the load path here
  test "a library's calls on the program's own classes answer as when it lists them" do
    out = capture_io(fn -> RuBEAM.CLI.run_file(@main, %{mode: :compile, load_path: [@library]}) end)
    assert out == File.read!("test/fixtures/library_calls.out")
  end

  # the atoms of a cached program's modules, by the class
  defp atoms(dir) do
    [index] = Path.wildcard(Path.join(dir, "*.cache"))
    e = index |> File.read!() |> :erlang.binary_to_term()

    for {m, f} <- e.mods, into: %{} do
      {:ok, {_, [atoms: atoms]}} = [dir, e.dir, f] |> Path.join() |> File.read!() |> :zlib.gunzip() |> :beam_lib.chunks([:atoms])
      {m |> inspect() |> String.split(".") |> List.last(), Enum.map(atoms, &to_string(elem(&1, 1)))}
    end
  end

  test "a library's code doesn't name the program's own classes, in a quick compile", %{dir: dir} do
    run = fn -> capture_io(fn -> RuBEAM.CLI.run_file(@main, %{mode: :compile, load_path: [@library], cache: true}) end) end
    named = fn -> for {m, as} <- atoms(dir), m =~ "Shelf", a <- as, c <- ~w[Book Lamp Trunk], String.ends_with?(a, "C_" <> c), uniq: true, do: c end

    run.()
    assert named.() == []

    # (as programs ship they're listed, and called directly)
    File.rm_rf!(dir)
    System.put_env("RUBEAM_QUICK_COMPILE", "0")
    run.()
    assert Enum.sort(named.()) == ["Book", "Lamp", "Trunk"]
  end

  test "a second program takes the library's classes that the first compiled", %{dir: dir} do
    other = Path.join(dir, "other.rb")
    File.mkdir_p!(dir)
    File.write!(other, String.replace(File.read!(@main), "require_relative \"library_calls/shelf\"", "require \"shelf\"") <> "\nputs \"and more\"\n")
    units = fn -> dir |> Path.join("units") |> File.ls!() |> Enum.sort() end

    run = fn file ->
      System.put_env("RUBEAM_TIME", "1")
      err = capture_io(:stderr, fn -> send(self(), {:out, capture_io(fn -> RuBEAM.CLI.run_file(file, %{mode: :compile, load_path: [@library], cache: true}) end)}) end)
      System.delete_env("RUBEAM_TIME")
      [n] = Regex.run(~r/(\d+) library classes compiled before/, err, capture: :all_but_first)
      assert_received {:out, out}
      {String.to_integer(n), out}
    end

    expected = File.read!("test/fixtures/library_calls.out")
    assert {0, ^expected} = run.(@main)
    made = units.()
    assert made != []

    {taken, out} = run.(other)
    assert taken == length(made)
    assert out == expected <> "and more\n"
    assert units.() == made

    # the least recently used go first
    [first | _] = made
    path = &Path.join([dir, "units", &1])
    File.touch!(path.(first), System.os_time(:second) + 60)
    RuBEAM.Cache.prune_units(File.stat!(path.(first)).size)
    assert units.() == [first]
  end
end
