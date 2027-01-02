defmodule RuBEAMTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO

  # Every snippet runs on both backends: the interpreter and the compiler (strict,
  # no fallback). Their output must be identical.
  defp run(code) do
    [i, c] = for mode <- [:interp, :compile], do: capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: mode}) end)
    assert c == i, "compiled output differs from interpreter"
    i
  end

  defp run_err(code) do
    [i, c] =
      for mode <- [:interp, :compile] do
        capture_io(:stderr, fn -> capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: mode}) end) end)
      end

    assert c == i, "compiled error differs from interpreter"
    i
  end

  describe "value semantics" do
    test "<< rebinds the variable, never touches the shared value" do
      assert run("a = [1]; b = a; b << 2; p a; p b") == "[1]\n[1, 2]\n"
    end

    test "hash []= is copy-on-write" do
      assert run("h = {a: 1}; g = h; g[:b] = 2; p h; p g") == "{a: 1}\n{a: 1, b: 2}\n"
    end

    test "bang methods rebind" do
      assert run("s = 'hi'; t = s; t.upcase!; puts s, t") == "hi\nHI\n"
    end

    test "compound index assignment" do
      assert run("c = {a: 1}; c[:a] += 5; c[:b] ||= 9; p c") == "{a: 6, b: 9}\n"
    end

    test "mutating a temporary is an error" do
      assert run_err("[1].push(2).push(3)") =~ "ImmutableError"
    end

    test "adding to what an object keeps, by a method the object doesn't have, is an error" do
      code = "class Bag; attr_reader :items; def initialize = @items = []; def add(x) = @items.push(x); end; b = Bag.new; b.add(1).push(2)"
      assert run_err(code) =~ "can't call 'push' on what the call before it returned"
      # (a tree, whose add returns the child)
      assert run_err("class T; def initialize = @l = nil; def add(x) = @l = T.new; end; t = T.new; t.add(1).add(2)") =~ "can't call 'add' on what"
      assert run_err("class T; def initialize = @l = []; def add(x) = (@l << T.new; @l.last); end; t = T.new; t.add(1).add(2)") =~ "can't call 'add' on what"
      # a class's own; and a reader that computes what it gives
      for code <- ["class R; def self.add(x) = (@l ||= []).push(x); end; R.add(1).push(2)",
                   "class I; attr_reader :l; end; class L; def initialize = @r = {m: []}; def l = @r[:m]; end; l = L.new; l.l << 2 << 3"] do
        err = capture_io(:stderr, fn -> capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) end)
        assert err =~ "on what the call before it returned"
      end
    end

    test "waiting with a lock of one thread's raises, without require \"monitor\"" do
      code = "class L; def initialize = (@m = Mutex.new; @c = ConditionVariable.new); def w(t = nil) = @m.synchronize { @c.wait(@m, t) }; end; p L.new.w(0.01); L.new.w"
      err = capture_io(:stderr, fn -> capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) end)
      assert err =~ "no other thread can signal"
    end
  end

  describe "blocks" do
    test "a call's block may rebind the caller's variables; an escaping lambda can't" do
      assert run("t = 0; p [1, 2].map { |x| t += x }, t") == "[1, 3]\n3\n"
      assert run("def each2 = (yield 1; yield 2)\nh = {}; each2 { |x| h[x] = x * 2 }; p h") == "{1 => 2, 2 => 4}\n"
      assert run_err("t = 0; f = -> { t = 1 }; f.()") =~ "can't reassign 't' inside a block"
    end

    test "builtin iterator blocks run as loops and may rebind outer locals" do
      assert run("t = 0; [1, 2].each { |x| t += x }; 3.times { |i| t += i }; p t") == "6\n"
      assert run("d = [0, 0]; 2.times { |j| d[j] = j + 5 }; p d") == "[5, 6]\n"
    end

    test "block-local variables and params are fine" do
      assert run("p [1, 2].map { |x| y = x * 2; y + 1 }") == "[3, 5]\n"
    end

    test "closures snapshot values" do
      assert run("x = 1; f = -> { x }; x = 2; p f.()") == "1\n"
    end

    test "break and next" do
      assert run("p [1, 2, 3].each { |x| break x if x == 2 }; p [1, 2, 3].map { |x| next 0 if x == 2; x }") ==
               "2\n[1, 0, 3]\n"
    end

    test "it and numbered params" do
      assert run("p [1, 2].map { it * 3 }, [1, 2].map { _1 + 1 }") == "[3, 6]\n[2, 3]\n"
    end
  end

  describe "objects" do
    @point """
    class Point
      attr_reader :x, :y
      def initialize(x, y) = (@x = x; @y = y)
      def shift(dx) = with(x: x + dx)
      def bad = (@x = 0)
    end
    """

    test "structural equality and with" do
      assert run(@point <> "a = Point.new(1, 2); p a.shift(3), a == Point.new(1, 2)") ==
               "#<Point x=4, y=2>\ntrue\n"
    end

    test "mutating methods (Swift-style): receivers and inout args are rebound, no aliasing" do
      code = ~S"""
      class Counter
        attr_reader :n, :log
        def initialize = (@n = 0; @log = [])
        def incr(by = 1) = (@n += by; note("incr #{by}"); self)
        def note(s) = @log << s
        def reset!
          return :already if @n == 0
          @n = 0
          :done
        end
      end
      def drive(c, k) = (k.times { |i| c.incr(i) }; c.note("driven"))
      def fill(list, k) = (k.times { |i| list << i }; nil)
      c = Counter.new
      c.incr(5)
      drive(c, 3)
      p c.n, c.log
      xs = []
      fill(xs, 3)
      p xs, c.reset!, c.reset!
      d = c
      d.incr(10)
      p c.n, d.n
      """

      assert run(code) ==
               ~s|8\n["incr 5", "incr 0", "incr 1", "incr 2", "driven"]\n[0, 1, 2]\n:done\n:already\n0\n10\n|
    end

    test "mutating self inside an escaping block is an error" do
      code = """
      class B
        def initialize = (@n = 0)
        def later = -> { @n += 1 }
      end
      B.new.later.call
      """

      assert run_err(code) =~ "ImmutableError"
    end

    test "a kept block that changes a local after its call returned is an error" do
      code = """
      class T
        def after(&b) = (@b = b)
        def fire = @b.call(5)
      end
      def run
        t = T.new
        x = 0
        t.after { |v| x = v }
        t.fire
        p x
      end
      run
      """

      # (the interpreter refuses it too, as it does any such block)
      err = capture_io(:stderr, fn -> capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) end)
      assert err =~ "can't change 'x' in a block that runs after the call"
    end

    test "break out of a core method that changes its receiver says what would be lost" do
      code = "def run\n  list = [1, 2, 3]\n  list.delete_if { |x| break x if x == 2; true }\n  p list\nend\nrun\n"
      err = capture_io(:stderr, fn -> capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) end)
      assert err =~ "can't break out of delete_if's block here"
    end

    test "classes can be reopened; a later definition replaces an earlier one, aliases keep the old" do
      assert run(@point <> "class Point\n  def sum = x + y\nend\np Point.new(1, 2).sum") == "3\n"

      src = """
      class G
        def hi = "hi"
      end
      class G
        alias_method :hi_without_shout, :hi
        def hi = hi_without_shout.upcase
      end
      p G.new.hi
      """

      assert run(src) == "\"HI\"\n"
    end

    test "data-style constructor from attrs" do
      assert run("class M; attr_reader :a, :b; end; p M.new(a: 1, b: 2), M.new(3, 4)") ==
               "#<M a=1, b=2>\n#<M a=3, b=4>\n"
    end

    test "inspect shows attributes as declared, whichever name was seen first" do
      _ = [:"@zq_second", :"@zq_first"]
      assert run("class M; attr_reader :zq_first, :zq_second; end; p M.new(1, 2)") == "#<M zq_first=1, zq_second=2>\n"
    end

    test "super and inheritance" do
      code = ~S"""
      class A; attr_reader :n; def initialize(n) = (@n = n); def hi = "A#{n}"; end
      class B < A; def initialize = super(7); def hi = super + "!"; end
      puts B.new.hi
      """

      assert run(code) == "A7!\n"
    end
  end

  describe "errors" do
    test "rescue by class with ensure" do
      code = """
      begin
        1 / 0
      rescue ZeroDivisionError => e
        puts "zde: " + e.message
      ensure
        puts "done"
      end
      """

      assert run(code) == "zde: divided by 0\ndone\n"
    end

    test "uncaught errors report line and class" do
      assert run_err("x = 1\nnope(x)") =~ "-e:2: undefined method 'nope'"
    end

    test "ARGV has what comes after the program, and a script may take from it" do
      code = "p ARGV; x = ARGV.shift; p x, ARGV, $*; ARGV.each { |a| puts a }; ARGV.clear; p ARGV.empty?"
      out = capture_io(fn -> RuBEAM.CLI.main(["-e", code, "a", "-b", "c d"]) end)
      assert out == ~s|["a", "-b", "c d"]\n"a"\n["-b", "c d"]\n["-b", "c d"]\n-b\nc d\ntrue\n|
    end

    test "--help and --version" do
      assert capture_io(fn -> RuBEAM.CLI.main(["--help"]) end) =~ "usage: rubeam [options] FILE.rb"
      assert capture_io(fn -> RuBEAM.CLI.main(["--version"]) end) =~ ~r/\Arubeam \d\S+ \(Ruby 4/
    end

    test "eval and binding say what to use instead" do
      for code <- [~s|eval("1")|, ~s|Kernel.eval("1")|, ~s|send(:eval, "1")|] do
        assert run_err(code) =~ "RuBEAM has no eval"
        assert run_err(code) =~ "Use instance_eval(source)"
      end

      for code <- ["binding", "proc { 1 }.binding"], do: assert(run_err(code) =~ "Pass the values in a Hash instead")
      # (a class's own is called)
      assert run("class Calc\n  def eval(x) = x * 2\n  def go = eval(4)\nend\np Calc.new.go") == "8\n"
    end
  end

  describe "yaml" do
    test "the event and node API, which has no events here, names what to use instead" do
      # (the interpreter can't run the shim: `module Psych` is a module)
      code = """
      require "yaml"
      def no_events
        yield
      rescue NotImplementedError => e
        e.message[/\\A\\S+/]
      end
      p [no_events { Psych::Handler.new },
         no_events { Psych::TreeBuilder.new },
         no_events { Psych::Nodes::Document.new },
         no_events { Psych::Visitors::ToRuby.new },
         no_events { Psych::ScalarScanner.new },
         no_events { Psych.parse("--- 1") }]
      p YAML.safe_load("a: 1")
      """

      assert capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) ==
               ~s|["Psych::Handler", "Psych::TreeBuilder", "Psych::Nodes::Document", "Psych::Visitors::ToRuby", "Psych::ScalarScanner", "Psych.parse"]\n{"a" => 1}\n|
    end
  end

  describe "concurrency" do
    test "spawn and pmap" do
      assert run("p [1, 2, 3].map { |n| spawn { n * 2 } }.map(&:value), (1..4).to_a.pmap { it ** 2 }") ==
               "[2, 4, 6]\n[1, 4, 9, 16]\n"
    end

    test "errors cross process boundaries" do
      assert run("f = spawn { raise 'x' }; begin; f.value; rescue => e; puts e.message; end") == "x\n"
    end
  end

  test "regexps: Ruby semantics on Elixir Regex, both backends match CRuby's recorded output" do
    expected = File.read!("test/fixtures/regexp.out")

    for mode <- [:interp, :compile] do
      out = capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/regexp.rb", %{mode: mode, load_path: []}) end)
      assert out == expected, "#{mode} differs"
    end
  end

  test "memoizing ivars in a method stores (the method is mutating)" do
    src = """
    class C
      def initialize = (@cache = {})
      def get(k) = @cache[k] ||= k * 2
      def one = @one ||= 1
    end
    c = C.new
    p c.get(2), c.get(2), c.one
    """

    assert run(src) == "4\n4\n1\n"
  end

  # core_ext: reopened String/Hash/Integer/Enumerable/Comparable, prepend, method_missing;
  # stdlib_shims: json, date, digest, openssl, delegate, singleton, securerandom, pack;
  # writeback: changes through readers / send / inout self reach the owner
  # Every test/fixtures/<name>.rb with a <name>.out, compiled, against CRuby's
  # recorded output: a new fixture is its two files, no list to add it to. The
  # few the interpreter runs too, and those a test of their own runs (with a
  # load path), are named here; both lists only shrink.
  @both_backends ~w(args_once collections2 element_order hash_literals_large is_a_own own_each_loops recursive_lambda syntax_more trailing_bound)
  @own_test ~w(regexp encoding encoding_zruby loofah_sanitize rack_app active_support_core)

  for path <- Path.wildcard("test/fixtures/*.rb") |> Enum.sort(),
      fixture = Path.basename(path, ".rb"),
      File.exists?("test/fixtures/#{fixture}.out"),
      fixture not in @own_test do
    @external_resource path
    test "fixture #{fixture}.rb matches CRuby's recorded output" do
      expected = File.read!("test/fixtures/#{unquote(fixture)}.out")
      modes = if unquote(fixture) in @both_backends, do: [:interp, :compile], else: [:compile]

      for mode <- modes do
        # (<name>.in is what it reads)
        input = case File.read("test/fixtures/#{unquote(fixture)}.in") do {:ok, s} -> s; _ -> "" end
        out = capture_io(input, fn -> RuBEAM.CLI.run_file("test/fixtures/#{unquote(fixture)}.rb", %{mode: mode, load_path: []}) end)
        assert {mode, out} == {mode, expected}
      end
    end
  end

  test "a patch is found for a gem's file, and for the same file in Ruby's own library" do
    for dir <- ["/r/lib/ruby/gems/4.0.0/gems/net-http-0.9.1/lib", "/r/lib/ruby/4.0.0"],
        do: assert {nil, "" <> _} = RuBEAM.Native.patch(dir <> "/net/http.rb")
  end

  test "__LINE__ in a required file is its own line; so is an error's" do
    dir = Path.join(System.tmp_dir!(), "rubeam_line_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "lib.rb"), "\nX = __LINE__\ndef boom\n  raise \"no\"\nend\n")
    File.write!(Path.join(dir, "bad.rb"), "\n\ndef (\n")
    File.write!(Path.join(dir, "a.rb"), "require_relative \"lib\"\np X, __LINE__\n")
    File.write!(Path.join(dir, "b.rb"), "require_relative \"bad\"\n")

    for mode <- [:interp, :compile] do
      assert capture_io(fn -> RuBEAM.CLI.run_file(Path.join(dir, "a.rb"), %{mode: mode, load_path: []}) end) == "2\n2\n"
      err = capture_io(:stderr, fn -> RuBEAM.CLI.run_file(Path.join(dir, "b.rb"), %{mode: mode, load_path: []}) end)
      assert err =~ ~r{bad\.rb:[34]: syntax error}
    end
  end

  test "a file with nothing but definitions compiles" do
    for src <- ["class T\n  def go = 1\nend\n", "def go = 1\n", "", "# nothing\n"], do: assert(run(src) == "")
  end

  test "reading a missing key of a defaulting hash doesn't store it (reads never mutate)" do
    assert run("h = Hash.new { |hh, k| hh[k] = [] }\np h[1], h.size\nh[1] << 5\np h") == "[]\n0\n{1 => [5]}\n"
  end
  test "what a rackup file does before it builds the app is outside of the builder's block" do
    split = &RuBEAM.CLI.before_builder(&1, "config.ru")
    assert split.("# a comment\nENV[\"A\"] = \"1\"\nrequire_relative \"app\"\nuse X\nrun App\n") == {"# a comment\nENV[\"A\"] = \"1\"\nrequire_relative \"app\"\n", "use X\nrun App\n"}
    assert split.("a = 1\nif a\n  use X\nend\nrun App") == {"a = 1\n", "if a\n  use X\nend\nrun App"}
    # a variable that the block would assign again
    assert split.("ENV[\"A\"] = \"1\"\napp = 1\nrequire \"x\"\nuse X\napp = 2\nrun app") == {"ENV[\"A\"] = \"1\"\n", "app = 1\nrequire \"x\"\nuse X\napp = 2\nrun app"}
    # (assigned again, but not by the block)
    assert split.("app = 1\napp = 2\nrun app") == {"app = 1\napp = 2\n", "run app"}
    assert split.("a = 1\nb = 2; run b") == {"a = 1\n", "b = 2; run b"}
    assert split.("def one = 1\na = one\nrun a") == {"def one = 1\na = one\n", "run a"}
    for src <- ["run App\n", "a = 1; run App", "a = [\n1]; run App", "def x", ""], do: assert(split.(src) == {"", src})
    # what the builder is, or has
    for st <- ["@a = 1", "@a ||= {}", "b = self", "self.use X", "send(:use, X)", "p options", "extend H", "def m = use(X)", "[X].each { |x| use x }"],
        do: assert(split.(st <> "\nrun App") == {"", st <> "\nrun App"})
  end

  test "a rackup file's setting is there for what it requires next" do
    dir = Path.join(System.tmp_dir!(), "rubeam_ru_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    File.write!(Path.join(dir, "lib_a.rb"), "SEEN = [ENV[\"RUBEAM_TEST_SET\"]]\n")
    {before, _} = RuBEAM.CLI.before_builder("app = nil\nENV[\"RUBEAM_TEST_SET\"] = \"yes\"\nrequire \"#{dir}/lib_a\"\napp = SEEN\nrun app\n", "config.ru")
    assert capture_io(fn -> RuBEAM.CLI.run_source(before <> "p app", "config.ru", %{mode: :compile}) end) == "[\"yes\"]\n"
  end

  test "the server keeps an HTTP/1.0 connection open when asked, and says so" do
    {:ok, l} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(l)
    :gen_tcp.close(l)
    handler = fn [_env, _input] -> [200, [["content-type", "text/plain"]], "ok"] end
    server = Task.async(fn -> RuBEAM.Native.Server.serve("127.0.0.1", port, handler, {:hash, [{"quiet", true}, {"max_requests", 2}]}) end)
    {:ok, s} = Enum.find_value(1..50, fn _ -> with {:error, _} <- :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false]), do: (Process.sleep(20); nil) end)

    for _ <- 1..2 do
      :ok = :gen_tcp.send(s, "GET / HTTP/1.0\r\nConnection: Keep-Alive\r\n\r\n")
      {:ok, resp} = :gen_tcp.recv(s, 0, 2000)
      assert resp =~ "connection: keep-alive\r\n"
      assert String.ends_with?(resp, "\r\n\r\nok")
    end

    :gen_tcp.close(s)
    Task.await(server)
  end

  test "the state of an execution is the thread's that started it" do
    cell = RuBEAM.Native.Cell.map()
    RuBEAM.Native.Cell.put_in(cell, :hook, nil)
    assert RuBEAM.Native.Cell.get_in(cell, :hook) == [nil]
    assert RuBEAM.Native.Cell.get_in(cell, :other) == nil
    message = fn -> try do RuBEAM.Native.Cell.get_in(cell, :hook) rescue e -> Exception.message(e) end end
    assert Task.await(Task.async(message)) =~ "ended by another"
  end

  test "a request past RUBEAM_REQUEST_MAX_HEAP is killed and answered 500, and the others go on" do
    on_exit(fn -> System.delete_env("RUBEAM_REQUEST_MAX_HEAP") end)

    handler = fn [{:mhash, %{"PATH_INFO" => path}, _}, _input] ->
      if path == "/grows", do: Enum.reduce(1..3_000_000, [], &[&1 | &2])
      [200, [["content-type", "text/plain"]], "ok"]
    end

    # (46,000: the VM would start a process with 46,422 words for it, over the limit)
    for max <- ["233", "46000", "1000000"] do
      System.put_env("RUBEAM_REQUEST_MAX_HEAP", max)
      {:ok, l} = :gen_tcp.listen(0, [])
      {:ok, port} = :inet.port(l)
      :gen_tcp.close(l)

      err =
        ExUnit.CaptureIO.capture_io(:stderr, fn ->
          server = Task.async(fn -> RuBEAM.Native.Server.serve("127.0.0.1", port, handler, {:hash, [{"quiet", true}, {"max_requests", 3}]}) end)

          for {path, status} <- [{"/a", if(max == "233", do: nil, else: "200")}, {"/grows", "500"}, {"/b", if(max == "233", do: nil, else: "200")}] do
            {:ok, s} = Enum.find_value(1..50, fn _ -> with {:error, _} <- :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false]), do: (Process.sleep(20); nil) end)
            :ok = :gen_tcp.send(s, "GET #{path} HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n")
            {:ok, resp} = :gen_tcp.recv(s, 0, 5000)
            # (233 words, the VM's least, may be too few for any request: it's answered all the same)
            assert resp =~ if(status, do: "HTTP/1.1 #{status} ", else: "HTTP/1.1 ")
            :gen_tcp.close(s)
          end

          Task.await(server)
        end)

      assert err =~ "RUBEAM_REQUEST_MAX_HEAP allows"
    end

    for {heap, max} <- [{"5000000", "46000"}, {"", "300"}, {"", ""}] do
      System.put_env("RUBEAM_REQUEST_HEAP", heap)
      System.put_env("RUBEAM_REQUEST_MAX_HEAP", max)
      {start, _, {fits, max}} = RuBEAM.Native.Server.request_heaps()
      assert start <= fits
      {pid, mon} = :erlang.spawn_opt(fn -> :ok end, [:monitor, min_heap_size: fits, max_heap_size: %{size: max, kill: true, error_logger: false}])
      assert_receive {:DOWN, ^mon, :process, ^pid, :normal}
    end

    System.delete_env("RUBEAM_REQUEST_HEAP")

    for bad <- ["abc", "0", "232", "-5"] do
      System.put_env("RUBEAM_REQUEST_MAX_HEAP", bad)
      assert_raise RuBEAM.RubyError, ~r/233 or more/, fn -> RuBEAM.Native.Server.request_heaps() end
    end
  end

  test "the server passes requests to the app, and its answers back, whole" do
    {:ok, l} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(l)
    :gen_tcp.close(l)

    handler = fn [{:mhash, env, keys}, input] ->
      assert Enum.sort(keys) == Enum.sort(Map.keys(env))

      case env["PATH_INFO"] do
        "/echo" -> [200, [["content-type", "text/plain"]], "#{env["REQUEST_METHOD"]} #{env["QUERY_STRING"]} #{env["SERVER_PROTOCOL"]} #{input}"]
        "/cookies" -> [200, [["Set-Cookie", "a=1"], ["Set-Cookie", "b=2"]], "c"]
        "/empty" -> [304, [["etag", "x"]], ""]
        "/raise" -> raise "no"
      end
    end

    big = 65 * 1024 * 1024

    requests = [
      {"POST /echo?q=1 HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n", 200, "POST q=1 HTTP/1.1 abcde"},
      {"POST /echo HTTP/1.1\r\nHost: a\r\nContent-Length: 3\r\n\r\nxyz", 200, "POST  HTTP/1.1 xyz"},
      {"HEAD /echo HTTP/1.1\r\nHost: a\r\n\r\n", 200, ""},
      {"GET /cookies HTTP/1.1\r\nHost: a\r\nAccept-Encoding: gzip\r\n\r\n", 200, "c"},
      {"GET /empty HTTP/1.1\r\nHost: a\r\n\r\n", 304, ""},
      {"GET /raise HTTP/1.1\r\nHost: a\r\n\r\n", 500, "Internal Server Error"},
      {["POST /echo HTTP/1.1\r\nHost: a\r\nContent-Length: #{big}\r\n\r\n", :binary.copy("x", big)], 413, ""},
      {["POST /echo HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n#{Integer.to_string(big, 16)}\r\n", :binary.copy("x", big), "\r\n0\r\n\r\n"], 413, ""}
    ]

    log =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        server = Task.async(fn -> RuBEAM.Native.Server.serve("127.0.0.1", port, handler, {:hash, [{"quiet", true}, {"max_requests", length(requests)}]}) end)

        for {request, status, body} <- requests do
          {:ok, s} = Enum.find_value(1..50, fn _ -> with {:error, _} <- :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false]), do: (Process.sleep(20); nil) end)
          # (an upload that's too large may be refused before all of it is sent)
          :gen_tcp.send(s, request)
          {:ok, resp} = :gen_tcp.recv(s, 0, 10_000)
          [head, got] = String.split(resp, "\r\n\r\n", parts: 2)
          assert {head |> String.split(" ") |> Enum.at(1) |> String.to_integer(), String.slice(got, 0, 50)} == {status, body}
          if body == "c", do: assert(head =~ "set-cookie: a=1\r\nset-cookie: b=2" and not (head =~ "content-encoding"))
          :gen_tcp.close(s)
        end

        Task.await(server)
      end)

    assert log =~ "500: no"
  end

  test "names from outside make no atoms: ivars, respond_to?, send, method_defined?" do
    code = """
    class Thing
      def initialize = @a = 1
    end
    t = Thing.new
    pre = "zq\#{rand(1_000_000_000)}_"
    5000.times do |i|
      n = "\#{pre}\#{i}"
      t.instance_variable_get("@\#{n}")
      t.instance_variable_defined?("@\#{n}")
      t.respond_to?(n)
      Thing.respond_to?(n)
      Thing.method_defined?(n)
      (t.public_send(n) rescue nil)
    end
    p 1
    """

    # (the first run compiles, and makes the program's own atoms)
    assert capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) == "1\n"
    before = :erlang.system_info(:atom_count)
    assert capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) == "1\n"
    assert :erlang.system_info(:atom_count) - before < 100
  end

  test "what RuBEAM can't do raises, and says what to do instead" do
    code = """
    require "async"
    require "pp"
    class MyPrinter < PP
    end
    def try
      yield
      puts "nothing raised"
    rescue Exception => e
      puts "\#{e.class}: \#{e.message}"
    end
    try { Async { 1 } }
    try { Async::Queue.new }
    try { MyPrinter.pp({ secret: 1 }, +"") }
    try { ["a"].each(&:capitalize!) }
    class Dsl
      def run(&b) = instance_exec(&b)
      def name = "dsl"
    end
    class User
      def name = "user"
      def other = Dsl.new.run { name }
    end
    try { User.new.other }
    """

    out = capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end)
    refute out =~ "nothing raised"
    refute out =~ "secret"
    assert [a, b, c, d, e] = String.split(out, "\n", trim: true)
    assert a =~ "use Thread.new" and b =~ "use Thread.new"
    assert c =~ "use pretty_inspect"
    assert d =~ "capitalize!"
    assert e =~ "calls User's name" and e =~ "as a parameter"
  end

  test "a regexp's limit that's shorter than RuBEAM's own raises" do
    code = ~S|begin; Regexp.new("a", timeout: 0.1); rescue ArgumentError => e; puts e.message; end|
    assert capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) =~ "give 1 or more"
  end

  test "a loop that changes its object, within one over the same object, raises" do
    code = """
    class Feed
      attr_accessor :n, :l
      def initialize(l) = (@l = l; @n = 0)
      def each
        @n += 1
        @l.each { |x| yield x }
      end
    end
    f = Feed.new([1, 2])
    begin
      f.each { |x| CHANGE }
    rescue NotImplementedError => e
      puts e.message
    end
    """

    for change <- ["f.each { |y| p y }", "f.n += 1", "f.l[x] = 1", "f.n = 2", "f.n += 1; next", "next if x == 2; f.n += 1"] do
      code = String.replace(code, "CHANGE", change)
      assert capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) =~ "Feed#each changes its object"
    end
  end

  # (docs/limits.md: the block has the object as it was before its `each`)
  test "a block that reads the object whose each called it sees it as it was before" do
    code = """
    class Counter
      attr_reader :n
      def initialize = @n = 0
      def each = (@n += 10; yield 1; yield 2)
    end
    f = Counter.new
    seen = []
    f.each { |x| seen << f.n }
    f.each { |x| seen << f.n }
    p seen, f.n
    """

    assert capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) == "[0, 0, 10, 10]\n20\n"
  end

  test "an object in an instance variable that its own each and the block both change raises" do
    code = """
    class Feed
      attr_accessor :n
      def initialize = @n = 0
      def each = (@n += 10; yield 1)
    end
    class Reader
      def initialize = @feed = Feed.new
      def run = @feed.each { |x| @feed.n += 1 }
    end
    Reader.new.run
    """

    assert capture_io(:stderr, fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) =~ "Feed#each changes its object"
  end

  test "an autoload whose path isn't known when the program is compiled raises" do
    code = "module Kit; path = 'a'; path = 'b' if ENV['HOME']; autoload :Thing, path; end"
    assert capture_io(:stderr, fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) =~ "autoload :Thing in Kit, with a path that isn't known"
  end

  test "a class method that mixes in a module where that can't be told ahead raises, with what to write instead" do
    refused = fn body ->
      code = """
      module Listed
        def self.included(base) = base.instance_variable_set(:@seen, base.instance_variable_get(:@options))
      end
      module Macro
        #{body}
      end
      class Rec; extend Macro; end
      class Item < Rec; acts_as_listed column: 1; end
      """

      capture_io(:stderr, fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end)
    end

    # (a question before it, a condition, and a hook that reads what the method set)
    for body <- ["def acts_as_listed(o = {}); return if include?(Listed); include Listed; end",
                 "def acts_as_listed(o = {}); include Listed if o[:column]; end",
                 "def acts_as_listed(o = {}); @options = o; include Listed; end"] do
      assert refused.(body) =~ "in the class's body"
    end
  end

  test "a class body's local assigned again after a block that may run later has read it raises" do
    for block <- ["F = (x = 1; -> { x })", "x = 1; define_method(:value) { x }", "x = 1; F = -> { x }"] do
      code = "class Held; #{block}; x = 2; end"
      assert capture_io(:stderr, fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) =~ "the local variable x of Held's body is assigned again after a block"
    end
  end

  test "Math.gamma of a fraction raises" do
    code = "begin; Math.gamma(0.5); rescue NotImplementedError => e; puts e.message; end"
    assert capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) =~ "gamma"
  end

  test "a for with a break over an infinite Range, and a method defined twice under a condition, raise" do
    code = "begin; for i in (1..Float::INFINITY); break if i > 2; end; rescue NotImplementedError => e; puts e.message; end"
    assert capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) =~ "endless"
    code = "class A; def who = 1; if ENV['HOME']; def who(x) = 2; end; end"
    assert capture_io(:stderr, fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: :compile}) end) =~ "with other parameters (who)"
  end

  test "a patch for one gem isn't another's that has the same files" do
    for {root, patched} <- [{"i18n-1.15.2", true}, {"i18n-1.15.2-java", true}, {"i18n-0a1b2c3d4e5f", true}, {"i18n", true}, {"slim-i18n-0.1.0", false}, {"slim-i18n", false}] do
      {replacement, nil} = RuBEAM.Native.patch("/ruby/lib/gems/#{root}/lib/i18n/locale/fallbacks.rb")
      assert {root, is_binary(replacement)} == {root, patched}
    end
    assert {nil, <<_::binary>>} = RuBEAM.Native.patch("/gems/rack-3.2.0/lib/rack/response.rb")
  end

  test "a patch says when the gem is of another version than it was written for" do
    patch = fn gem -> capture_io(:stderr, fn -> assert {<<_::binary>>, nil} = RuBEAM.Native.patch("/gems/#{gem}/lib/rouge.rb") end) end
    assert patch.("rouge-4.7.0") == ""
    assert patch.("rouge-5.1.0") =~ "written for version 4 of the gem, and this is 5.1.0"
  end
end
