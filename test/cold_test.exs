defmodule RuBEAM.ColdTest do
  # (sets environment variables, which are the whole VM's)
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO

  setup do
    dir = Path.join(System.tmp_dir!(), "rubeam_cold_test_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    vars = %{"RUBEAM_CACHE_DIR" => Path.join(dir, "cache"), "RUBEAM_USED" => Path.join(dir, "used.txt"), "RUBEAM_QUICK_COMPILE" => nil}
    prev = Map.new(vars, fn {k, _} -> {k, System.get_env(k)} end)
    set = fn vars -> for {k, v} <- vars, do: if(v, do: System.put_env(k, v), else: System.delete_env(k)) end
    set.(vars)

    on_exit(fn ->
      set.(prev)
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  # a run in a VM that has none of the program loaded, as the next one's
  defp run(dir), do: run(Path.join(dir, "main.rb"), [dir])

  defp run(main, load_path) do
    for m <- :erlang.loaded(), String.starts_with?(Atom.to_string(m), "Elixir.RuBEAM.Prog."), String.contains?(Atom.to_string(m), ".C_") do
      :code.purge(m)
      :code.delete(m)
      :code.purge(m)
    end

    capture_io(fn -> RuBEAM.CLI.run_file(main, %{mode: :compile, load_path: load_path, cache: true}) end)
  end

  defp loaded(class) do
    [m] = for m <- :erlang.loaded(), String.ends_with?(Atom.to_string(m), ".C_" <> class), do: m
    if function_exported?(m, :__left_out__, 1), do: :slim, else: :whole
  end

  defp misses(dir), do: Path.wildcard(Path.join([dir, "cache", "*.used"])) |> Enum.map_join(&File.read!/1) |> String.split("\n", trim: true)

  @lib """
  class Shelf
    attr_reader :books
    def initialize(books) = (@books = books)
    def first = @books.first
    def label = "shelf of \#{size}"
    def size = @books.size
    def add!(b) = (@books << b; self)
    def each(&) = @books.each(&)
    def longest = @books.max_by { |b| width(b) }
    def titles(sep: ", ") = map_titles.join(sep)
    def find(t)
      @books.each { |b| return b if b == t }
      raise KeyError, "no \#{t}"
    end
    def ==(other) = other.is_a?(Shelf) && books == other.books
    def self.of(*books) = new(books)
    def self.empty = new([])
    #{for i <- 1..12, do: "def unused_#{i}(a) = a + #{i}\n  "}
    private
    def width(b) = b.length
    def map_titles = @books.map(&:capitalize)
  end
  """

  @main """
  require "shelf"
  class Mine < Shelf
    def label = super + "!"
    #{for i <- 1..12, do: "def own_#{i} = #{i}\n  "}
  end
  s = Shelf.of("b", "abc")
  puts s.label, s.first
  if ARGV.any? || File.exist?(File.join(__dir__, "more"))
    s.add!("de")
    puts s.size, s.longest, s.titles(sep: "/"), s.respond_to?(:unused_3), s.respond_to?(:nothing), s.unused_3(1), s == Shelf.of("b", "abc", "de")
    begin
      s.find("x")
    rescue KeyError => e
      puts e.message
    end
    puts Shelf.empty.size
    m = Mine.of("q")
    puts m.label, m.own_7, m.unused_4(1), m.add!("r").size
    s.each { |b| print b, " " }
    puts [1, 2].map { |x| s.unused_5(x) }.sum
  end
  """

  test "a class has the methods listed until another is called, and all of them from then on", %{dir: dir} do
    File.write!(Path.join(dir, "shelf.rb"), @lib)
    File.write!(Path.join(dir, "main.rb"), @main)
    File.write!(Path.join(dir, "used.txt"), "C_Shelf initialize label size first .of\n")

    short = "shelf of 2\nb\n"
    long = short <> "3\nabc\nB/Abc/De\ntrue\nfalse\n4\ntrue\nno x\n0\nshelf of 1!\n7\n5\n2\nb abc de 13\n"

    # (the compile's own run has the whole class)
    assert run(dir) == short
    assert run(dir) == short
    assert loaded("Shelf") == :slim
    assert misses(dir) == []

    # (the program is the same, what it calls isn't)
    File.write!(Path.join(dir, "more"), "")
    assert run(dir) == long
    assert loaded("Shelf") == :whole
    assert Enum.any?(misses(dir), &(&1 =~ "C_Shelf "))

    # the next run has it whole from the start
    n = length(misses(dir))
    assert run(dir) == long
    assert loaded("Shelf") == :whole
    assert length(misses(dir)) == n
  end

  test "processes that miss at once load the class once, and none is stopped", %{dir: dir} do
    File.write!(Path.join(dir, "shelf.rb"), @lib)

    File.write!(Path.join(dir, "main.rb"), """
    require "shelf"
    s = Shelf.of("b", "abc")
    puts s.label
    slow = Thread.new { s.each { |b| sleep 0.05 }; s.label }
    puts 40.times.map { |i| Thread.new { s.unused_1(i) + s.unused_2(i) } }.map(&:value).sum
    puts slow.value
    """)

    File.write!(Path.join(dir, "used.txt"), "C_Shelf initialize label size .of each\n")
    out = "shelf of 2\n1680\nshelf of 2\n"
    assert run(dir) == out
    assert run(dir) == out
    assert loaded("Shelf") == :whole
    assert length(misses(dir)) == 1
  end

  test "a method the program adds to a library's class stays", %{dir: dir} do
    File.write!(Path.join(dir, "shelf.rb"), @lib)
    File.mkdir_p!(Path.join(dir, "app"))
    File.write!(Path.join([dir, "app", "more.rb"]), "module Count\n  def count_all = size * 2\nend\nclass Shelf\n  include Count\n  def sign = \"to let\"\n  def self.pair = new([1, 2])\nend\n")
    main = Path.join([dir, "app", "main.rb"])
    File.write!(main, "require \"shelf\"\nrequire_relative \"more\"\ns = Shelf.pair\nputs s.sign, s.count_all\n")
    File.write!(Path.join(dir, "used.txt"), "C_Shelf initialize size\n")
    File.mkdir_p!(Path.join(dir, "lib"))
    File.rename!(Path.join(dir, "shelf.rb"), Path.join([dir, "lib", "shelf.rb"]))
    go = fn -> run(main, [Path.join(dir, "lib")]) end
    assert go.() == "to let\n4\n"
    assert go.() == "to let\n4\n"
    assert {loaded("Shelf"), misses(dir)} == {:slim, []}
  end

  test "what a program missed goes with its last entry", %{dir: dir} do
    File.write!(Path.join(dir, "shelf.rb"), @lib)
    File.write!(Path.join(dir, "main.rb"), "require \"shelf\"\nputs Shelf.of(1).unused_2(1)\n")
    File.write!(Path.join(dir, "other.rb"), "puts 1\n")
    File.write!(Path.join(dir, "used.txt"), "C_Shelf initialize .of\n")
    # (the compile's own run has the whole class)
    run(dir)
    run(dir)
    assert misses(dir) != []
    run(Path.join(dir, "other.rb"), [dir])
    assert misses(dir) != []
    for f <- Path.wildcard(Path.join([dir, "cache", "*.cache"])), do: File.rm!(f)
    File.write!(Path.join(dir, "other.rb"), "puts 2\n")
    run(Path.join(dir, "other.rb"), [dir])
    assert misses(dir) == []
  end

  test "RUBEAM_EAGER_LOAD=1 loads the slim version", %{dir: dir} do
    File.write!(Path.join(dir, "shelf.rb"), @lib)
    File.write!(Path.join(dir, "main.rb"), "require \"shelf\"\nputs 1\nputs Shelf.of(1).unused_2(1) if ARGV.size > 5\n")
    File.write!(Path.join(dir, "used.txt"), "C_Shelf first\n")
    assert run(dir) == "1\n"
    System.put_env("RUBEAM_EAGER_LOAD", "1")
    assert run(dir) == "1\n"
    assert loaded("Shelf") == :slim
  after
    System.delete_env("RUBEAM_EAGER_LOAD")
  end

  test "a list of used methods doesn't touch the program's own classes", %{dir: dir} do
    File.write!(Path.join(dir, "shelf.rb"), "")
    File.write!(Path.join(dir, "main.rb"), @lib <> "puts Shelf.of(1).unused_9(1)\n")
    File.write!(Path.join(dir, "used.txt"), "C_Shelf first\n")
    assert run(dir) == "10\n"
    assert run(dir) == "10\n"
    assert loaded("Shelf") == :whole
    assert misses(dir) == []
  end

  test "what the main file adds to a class of a shim stays", %{dir: dir} do
    File.write!(Path.join(dir, "main.rb"), """
    require "set"
    class Set
      attr_accessor :app_note
      def app_label = "a set of \#{size}"
      def self.app_of(*all) = new(all)
    end
    s = Set.app_of(1, 2)
    s.app_note = 3
    puts s.app_label, s.app_note
    """)

    File.write!(Path.join(dir, "used.txt"), "C_Set initialize size .new\n")
    for _ <- 1..2, do: assert(run(dir) == "a set of 2\n3\n")
    assert {loaded("Set"), misses(dir)} == {:slim, []}
  end

  test "so does one whose name another shim's class has", %{dir: dir} do
    File.write!(Path.join(dir, "main.rb"), """
    require "set"
    require "stringio"
    class Set
      def getc = "a set of \#{size}"
    end
    puts Set.new([1, 2]).getc, StringIO.new("x").getc
    """)

    File.write!(Path.join(dir, "used.txt"), "C_Set initialize size\n")
    for _ <- 1..2, do: assert(run(dir) == "a set of 2\nx\n")
    assert {loaded("Set"), misses(dir)} == {:slim, []}
  end

  test "what's a shim's is noted for each program that a process compiles" do
    shims = fn source ->
      RuBEAM.Loader.expand(RuBEAM.Parser.parse_string!(source, "main.rb"), "main.rb")
      for k <- [:rubeam_shim_classes, :rubeam_shim_methods], do: Process.get(k, MapSet.new()) |> Enum.count(&(inspect(&1) =~ "StringScanner"))
    end

    assert Enum.all?(shims.("require \"strscan\""), &(&1 > 0))
    assert shims.("class StringScanner; end") == [0, 0]
  end

  test "a program that is recorded may delete the variable that says where to", %{dir: dir} do
    System.put_env("RUBEAM_RECORD_USED", dir)
    on_exit(fn -> System.delete_env("RUBEAM_RECORD_USED") end)
    File.write!(Path.join(dir, "main.rb"), "ENV.delete(\"RUBEAM_RECORD_USED\")\nputs 1\n")
    File.write!(Path.join(dir, "used.txt"), "")
    assert run(dir) == "1\n"
    assert File.exists?(Path.join(dir, "#{System.pid()}.used"))
  end

  test "classes whose names differ only by case are each other's neither slim nor whole", %{dir: dir} do
    # (one file on a Mac; of the last, only the slim version's name fits a file's)
    more = for i <- 1..12, do: "  def m#{i} = #{i}\n"
    names = ~w(YAML9 Yaml9 Json2 JSON2 L#{String.duplicate("o", 202)})
    File.write!(Path.join(dir, "lib.rb"), for(n <- names, do: "class #{n}\n  def who = \"#{n}\"\n#{more}end\n"))
    File.write!(Path.join(dir, "used.txt"), Enum.map(names, &"C_#{&1} initialize\n"))
    File.write!(Path.join(dir, "main.rb"), "require \"lib\"\nclass Uri; end\nclass URI; def m = 1; end\nputs [#{Enum.join(names, ", ")}].map { |c| c.new.who }, URI.new.m\n")
    out = Enum.map_join(names, &(&1 <> "\n")) <> "1\n"
    # (after a class was loaded whole, its file is the whole one)
    for eager <- [nil, "1"], _ <- 1..3 do
      if eager, do: System.put_env("RUBEAM_EAGER_LOAD", eager)
      assert run(dir) == out
    end
  after
    System.delete_env("RUBEAM_EAGER_LOAD")
  end

  test "a function that a class has by the time it's asked for a missing one is called", %{dir: dir} do
    # (as when another process put the whole class in place in between)
    File.write!(Path.join(dir, "used.txt"), "")
    File.write!(Path.join(dir, "main.rb"), "class Whole\n  def to_s = \"mine\"\nend\nputs Whole.new.to_s\n")
    assert run(dir) == "mine\n"
    [m] = for m <- :erlang.loaded(), String.ends_with?(Atom.to_string(m), ".C_Whole"), do: m
    f = Enum.find([:rb_to_s__plain, :rb_to_s], &function_exported?(m, &1, 4))
    self = %RuBEAM.Obj{class: "Whole", mod: m, ivars: %{}}
    assert m."$handle_undefined_function"(f, [self, [], nil, nil]) == "mine"
    assert RuBEAM.Runtime.exported?(m, f)
    refute RuBEAM.Runtime.exported?(m, :rb_nothing)
  end

  test "an accessor the program adds to a library's class stays", %{dir: dir} do
    File.write!(Path.join(dir, "shelf.rb"), @lib)
    File.write!(Path.join(dir, "main.rb"), "require \"shelf\"\nclass Shelf\n  attr_accessor :owner\nend\ns = Shelf.of(\"b\")\ns.owner = \"me\"\nputs s.owner, s.label\n")
    File.write!(Path.join(dir, "used.txt"), "C_Shelf initialize label size .of\n")
    for _ <- 1..2, do: assert run(dir) == "me\nshelf of 1\n"
    assert loaded("Shelf") == :slim
    [m] = for m <- :erlang.loaded(), String.ends_with?(Atom.to_string(m), ".C_Shelf"), do: m
    assert for(f <- [:rb_owner, :"rb_owner=", :rb_books], do: m.__left_out__(f)) == [false, false, true]
  end

  test "another list is another program", %{dir: dir} do
    File.write!(Path.join(dir, "shelf.rb"), @lib)
    File.write!(Path.join(dir, "main.rb"), @main)
    File.write!(Path.join(dir, "used.txt"), "C_Shelf initialize label size first .of\n")
    for _ <- 1..2, do: run(dir)
    assert loaded("Shelf") == :slim
    File.write!(Path.join(dir, "used.txt"), "")
    for _ <- 1..2, do: run(dir)
    assert loaded("Shelf") == :whole
  end
end
