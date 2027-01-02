defmodule CompilerTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO

  defp both(code) do
    [i, c] = for mode <- [:interp, :compile], do: capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: mode}) end)
    assert c == i
    c
  end

  defp err(code, mode \\ :compile),
    do: capture_io(:stderr, fn -> capture_io(fn -> RuBEAM.CLI.run_source(code, "-e", %{mode: mode}) end) end)

  test "a regexp that tries too long raises, where it said there's no match" do
    out =
      run_source("""
      def try
        yield
      rescue Regexp::TimeoutError => e
        e.message[0, 20]
      end
      s = "a" * 60 + "!"
      re = /^(?:(?:a|aa)+b|.*!)$/
      p try { re.match?(s) }, try { s =~ re }, try { s.match(re) }, try { s.sub(re, "") }, try { s.gsub(re, "") }
      p try { s.scan(re) }, try { s.split(re) }, try { s[re] }, try { !!(s !~ re) }, try { ("b" * 9 + s).split(/b|^(?:a|aa)+c/).size }
      p re.match?("a" * 9 + "!"), Regexp::TimeoutError.superclass
      """)

    given_up = String.duplicate(inspect("regexp match timeout") <> "\n", 9)
    assert {given_up <> "10\ntrue\nRegexpError\n", ""} == out
  end

  test "while threads rebound locals, with break and next" do
    assert both(~S"""
           i = 0
           s = 0
           while i < 10
             i += 1
             next if i.even?
             break if i > 7
             s += i
           end
           p [i, s]
           """) == "[9, 16]\n"
  end

  test "if/case/rescue rebind outer locals" do
    assert both(~S"""
           x = 1
           if x > 0 then y = 2 else x = 5 end
           case x
           when 1 then z = :one
           when Integer then z = :int
           end
           begin
             w = 1
             raise ArgumentError, "no"
           rescue ArgumentError => e
             w = e.message
           ensure
             v = 3
           end
           p [x, y, z, w]
           """) == "[1, 2, :one, \"no\"]\n"
  end

  test "mutation inside loops rebinds" do
    assert both("a = []; i = 0; while i < 3; a << i * i; i += 1; end; p a") == "[0, 1, 4]\n"
  end

  test "super, inherited methods, class methods, early return" do
    assert both(~S"""
           class Animal
             attr_reader :name
             def initialize(name) = (@name = name)
             def speak = "..."
             def describe
               return "silent #{name}" if speak == "..."
               "#{name} says #{speak}"
             end
             def self.create(n) = new(n)
           end
           class Dog < Animal
             def initialize(name, breed)
               super(name)
               @breed = breed
             end
             def speak = "woof (#{@breed})"
           end
           puts Animal.create("rock").describe, Dog.new("rex", "lab").describe
           p Dog.new("a", "b").is_a?(Animal)
           """) == "silent rock\nrex says woof (lab)\ntrue\n"
  end

  test "optional, splat and keyword params" do
    assert both(~S"""
           def f(a, b = a * 2, *rest, k: 1) = [a, b, rest, k]
           p f(1), f(1, 2, 3, 4, k: 5)
           """) == "[1, 2, [], 1]\n[1, 2, [3, 4], 5]\n"
  end

  test "signatures become guards" do
    code = ~S"""
    #: (Integer) -> Integer
    def double(n) = n * 2
    p double(21)
    double("x")
    """

    assert err(code) =~ "TypeError"
    assert capture_io(fn -> err(code) end) == ""
    assert err("#: (Integer) -> String\ndef f(n) = n\nf(1)") =~ "TypeError"
  end

  test "unsupported constructs fall back to the interpreter in auto mode" do
    assert capture_io(fn -> RuBEAM.CLI.run_source("class A; x = 1; end; puts :ok") end) == "ok\n"
  end

  test "lambdas keep arity and curry" do
    assert both("f = ->(a, b) { a + b }; p f.arity, f.curry[1][2], f.(3, 4), f.lambda?") == "2\n3\n7\ntrue\n"
  end

  test "append-only loop accumulators keep Ruby order in every exit path" do
    assert both(~S"""
           a = [9]
           s = "x"
           i = 0
           while i < 6
             i += 1
             next if i == 2
             if i.odd? then a << i else a.push(i * 10) end
             s << i.to_s
             break if i == 5
           end
           p a, s
           b = []
           j = 0
           while j < 3
             b << j
             b << b.size      # reads b: must not be rewritten
             j += 1
           end
           p b
           c = []
           k = 0
           while k < 3
             c << k
             k += 1
           end
           d = c
           d << 99
           p c, d
           """) == "[9, 1, 3, 40, 5]\n\"x1345\"\n[0, 1, 1, 3, 2, 5]\n[0, 1, 2]\n[0, 1, 2, 99]\n"
  end

  test "vec-mode locals (OTP :array) match list semantics" do
    out =
      both(~S"""
      def total(xs) = xs.sum
      a = [10, 20, 30]
      s = "hey"
      i = 0
      while i < 3
        a[i] += 1
        a << a[-1] * 2 if i == 0
        s[i]
        i += 1
      end
      p a, a[-2], a[99], a.size, a.first, a.last, a.empty?, s
      a[7] = :far
      p a
      x = a.pop
      p x, a, a[1..2], total(a.first(2))
      b = []
      j = 0
      while j < 4
        b.push(j * j)
        b[j] = b[j] + 1 if j.odd?
        j += 1
      end
      c = b
      c[0] = 99
      p b, c, b.map { |e| e * 2 }, b == [0, 2, 4, 10]
      """)

    assert out == """
           [11, 21, 31, 60]
           31
           nil
           4
           11
           60
           false
           "hey"
           [11, 21, 31, 60, nil, nil, nil, :far]
           :far
           [11, 21, 31, 60, nil, nil, nil]
           [21, 31]
           32
           [0, 2, 4, 10]
           [99, 2, 4, 10]
           [0, 4, 8, 20]
           true
           """
  end

  # bump mutates its parameter, so xs is inout (rebound, as Ruby callers expect)
  test "array parameters indexed in a loop are converted on entry" do
    assert both(~S"""
           def bump(a, by: 1)
             i = 0
             while i < a.length
               a[i] += by
               i += 1
             end
             a
           end

           def chars(s)
             out = []
             i = 0
             while i < s.size
               out << s[i]
               i += 1
             end
             out
           end

           def maybe(a = nil)
             return :none if a.nil?
             i = 0
             while i < a.size
               a[i] = a[i] * 2
               i += 1
             end
             a
           end

           xs = [1, 2, 3]
           ys = bump(xs, by: 10)
           p xs, ys, bump(ys), chars("hey"), maybe, maybe([1, 2])
           """) == "[11, 12, 13]\n[12, 13, 14]\n[12, 13, 14]\n[\"h\", \"e\", \"y\"]\n:none\n[2, 4]\n"
  end

  test "vec arrays flow through helper chains, signatures and plain callers" do
    assert both(~S"""
           def get(a, i) = a[i]
           #: (Array, Integer) -> Integer
           def typed_get(a, i) = a[i] + 0
           def step(a, i) = get(a, i) + typed_get(a, i)
           def show(a) = a.inspect

           class Grid
             def cell(cells, i) = cells[i]
             def sum(cells)
               s = 0
               i = 0
               while i < cells.size
                 s += cell(cells, i)
                 i += 1
               end
               s
             end
           end

           a = [1, 2, 3, 4]
           s = 0
           i = 0
           while i < 4
             s += step(a, i)
             a[i] = a[i] * 10
             i += 1
           end
           p s, a, Grid.new.sum(a), show(a), get([5, 6], 1), step([1, 1], 0)
           """) == "20\n[10, 20, 30, 40]\n100\n\"[10, 20, 30, 40]\"\n6\n2\n"
  end

  test "a require that runs later, of a file RuBEAM supplies itself, is of one that's loaded" do
    {out, err} = run_source(~s|require "stringio"\ncase ENV["NO_SUCH"]\nwhen "a" then 1\nelse\n  require "stringio"\n  puts StringIO.new("x").read\nend\n|)
    assert {out, err} == {"x\n", ""}
  end

  test "require/require_relative load once at compile time; modules are namespaces" do
    out =
      capture_io(fn ->
        RuBEAM.CLI.run_file("test/fixtures/req/main.rb", %{mode: :compile, load_path: []})
      end)

    assert out == "[10, 21, 32]\n80\n10\n"
    assert err("require 'nope/missing'") =~ "cannot load such file -- nope/missing"
  end

  @text_gem (try do
               {out, 0} = System.cmd("ruby", ["-e", "print Gem::Specification.find_by_name('text', '1.3.1').full_gem_path + '/lib'"], stderr_to_stdout: true)
               out
             rescue
               _ -> nil
             end)

  if @text_gem do
    test "the unmodified text gem (all algorithms) matches CRuby" do
      out =
        capture_io(fn ->
          RuBEAM.CLI.run_file("gemtest/run_text.rb", %{mode: :compile, load_path: [@text_gem]})
        end)

      assert out == File.read!("gemtest/run_text.out")
    end
  end

  @diff_lcs (try do
               {out, 0} = System.cmd("ruby", ["-e", "print Gem::Specification.find_by_name('diff-lcs', '1.6.2').full_gem_path + '/lib'"], stderr_to_stdout: true)
               out
             rescue
               _ -> nil
             end)

  if @diff_lcs do
    test "the unmodified diff-lcs gem (mutable callback objects) matches CRuby" do
      out =
        capture_io(fn ->
          RuBEAM.CLI.run_file("gemtest/run_lcs.rb", %{mode: :compile, load_path: [@diff_lcs]})
        end)

      assert out == File.read!("gemtest/run_lcs.out")
    end
  end

  # recorded from the real nokogiri gem (1.19.7, libxml2)
  # Loofah (+ crass) run unmodified from the installed gems; output from CRuby + Nokogiri
  @gem_libs (try do
               {out, 0} = System.cmd("ruby", ["-e", "print %w[loofah crass].map { |g| Gem::Specification.find_by_name(g).full_gem_path + '/lib' }.join(',')"], stderr_to_stdout: true)
               String.split(out, ",")
             rescue
               _ -> nil
             end)

  if @gem_libs do
    test "loofah sanitizes like CRuby + Nokogiri" do
      out = capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/loofah_sanitize.rb", %{mode: :compile, load_path: @gem_libs}) end)
      assert out == File.read!("test/fixtures/loofah_sanitize.out")
    end
  end

  # Rack 3.2 runs unmodified (Builder, URLMap, Request, Response, MockRequest, middleware)
  @rack_lib (try do
               {out, 0} = System.cmd("ruby", ["-e", "print Gem::Specification.find_by_name('rack').full_gem_path + '/lib'"], stderr_to_stdout: true)
               out
             rescue
               _ -> nil
             end)

  if @rack_lib do
    @tag timeout: 600_000
    test "a Rack app with middleware runs like CRuby" do
      out = capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/rack_app.rb", %{mode: :compile, load_path: [@rack_lib]}) end)
      assert out == File.read!("test/fixtures/rack_app.out")
    end
  end

  # ActiveSupport 8.1 core extensions, unmodified apart from shims/patches
  @as_lib (try do
             {out, 0} = System.cmd("ruby", ["-e", "print Gem::Specification.find_by_name('activesupport').full_gem_path + '/lib'"], stderr_to_stdout: true)
             out
           rescue
             _ -> nil
           end)

  if @as_lib do
    @tag timeout: 600_000
    test "ActiveSupport core extensions run like CRuby" do
      out = capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/active_support_core.rb", %{mode: :compile, load_path: [@as_lib]}) end)
      assert out == File.read!("test/fixtures/active_support_core.out")
    end
  end

  test "strict mode: while the server runs, a core class gets no new methods" do
    {:ok, l} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(l)
    :gen_tcp.close(l)
    System.put_env("PORT", Integer.to_string(port))

    task =
      Task.async(fn ->
        capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/server_strict.rb", %{mode: :compile, load_path: []}) end)
      end)

    sock = Enum.find_value(1..200, fn _ ->
      case :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false]) do
        {:ok, s} -> s
        _ -> (Process.sleep(50); nil)
      end
    end)

    :ok = :gen_tcp.send(sock, "GET / HTTP/1.1\r\nHost: h\r\nConnection: close\r\n\r\n")
    resp = Enum.reduce_while(1..50, "", fn _, acc ->
      case :gen_tcp.recv(sock, 0, 2000) do {:ok, d} -> {:cont, acc <> d}; _ -> {:halt, acc} end
    end)

    assert resp =~ "true false String#late defined after the app booted: core classes"
    assert resp =~ "RUBEAM_STRICT=0"
    assert Task.await(task, 60_000) == "true\n"
  end

  test "rubeam/server serves a Rack app over HTTP/1.1 (keep-alive, bodies, chunked)" do
    {:ok, l} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(l)
    :gen_tcp.close(l)
    System.put_env("PORT", Integer.to_string(port))

    task =
      Task.async(fn ->
        capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/server.rb", %{mode: :compile, load_path: []}) end)
      end)

    sock = Enum.find_value(1..200, fn _ ->
      case :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false]) do
        {:ok, s} -> s
        _ -> (Process.sleep(50); nil)
      end
    end)

    recv_all = fn sock, want ->
      Enum.reduce_while(1..50, "", fn _, acc ->
        if String.contains?(acc, want), do: {:halt, acc}, else: (case :gen_tcp.recv(sock, 0, 2000) do {:ok, d} -> {:cont, acc <> d}; _ -> {:halt, acc} end)
      end)
    end

    :ok = :gen_tcp.send(sock, "GET /a/b?x=1 HTTP/1.1\r\nHost: example.test:80\r\nUser-Agent: t\r\n\r\n")
    r1 = recv_all.(sock, "in=")
    assert r1 =~ "HTTP/1.1 201 Created\r\n"
    assert r1 =~ "set-cookie: a=1\r\nset-cookie: b=2\r\n"
    assert r1 =~ "GET /a/b q=x=1 host=example.test type= ua=t in="

    :ok = :gen_tcp.send(sock, "POST /p HTTP/1.1\r\nHost: h\r\nContent-Type: text/plain\r\nContent-Length: 5\r\n\r\nhello")
    assert recv_all.(sock, "in=hello") =~ "POST /p q= host=h type=text/plain ua= in=hello"

    :ok = :gen_tcp.send(sock, "PUT /c HTTP/1.1\r\nHost: h\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n")
    r3 = recv_all.(sock, "in=abcde")
    assert r3 =~ "connection: close"
    assert r3 =~ "PUT /c q= host=h type= ua= in=abcde"
    :gen_tcp.close(sock)

    assert Task.await(task, 120_000) == "served\n"
  end

  test "rubeam/server makes the Rack env, and takes headers and bodies as an app may give them" do
    {:ok, l} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(l)
    :gen_tcp.close(l)
    System.put_env("PORT", Integer.to_string(port))

    get = fn path, headers ->
      {:ok, s} = Enum.find_value(1..400, fn _ -> with {:error, _} <- :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false]), do: (Process.sleep(50); nil) end)
      :ok = :gen_tcp.send(s, ["GET #{path} HTTP/1.1\r\n", for({k, v} <- headers, do: [k, ": ", v, "\r\n"]), "Connection: close\r\n\r\n"])
      read = fn read, acc -> case(:gen_tcp.recv(s, 0, 5000), do: ({:ok, d} -> read.(read, acc <> d); _ -> acc)) end
      [head, body] = read.(read, "") |> String.split("\r\n\r\n", parts: 2)
      :gen_tcp.close(s)
      {head, body}
    end

    env = fn path, headers -> get.(path, headers) |> elem(1) |> String.split("\n", trim: true) |> Map.new(&List.to_tuple(String.split(&1, "=", parts: 2))) end

    log =
      capture_io(:stderr, fn ->
        task = Task.async(fn -> capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/server_env.rb", %{mode: :compile, load_path: []}) end) end)

        e = env.("/env?a=1", [{"Host", "x.test:81"}, {"Cookie", "a=1"}, {"Cookie", "b=2"}, {"X-Odd_Name", "o"}, {"X-Odd-Name", "p"}, {"Content-Type", "t/x"}, {"If-None-Match", ""}])
        assert %{"SERVER_NAME" => "x.test", "SERVER_PORT" => "81", "HTTP_HOST" => "x.test:81", "HTTP_COOKIE" => "a=1; b=2", "HTTP_X_ODD_NAME" => "o, p"} = e
        assert %{"CONTENT_TYPE" => "t/x", "HTTP_IF_NONE_MATCH" => "", "QUERY_STRING" => "a=1", "REMOTE_ADDR" => "127.0.0.1", "added" => "1", "SCRIPT_NAME" => ""} = e
        refute Map.has_key?(e, "HTTP_CONTENT_TYPE")
        assert %{"SERVER_NAME" => "[::1]", "SERVER_PORT" => "82"} = env.("/env", [{"Host", "[::1]:82"}])
        assert %{"SERVER_NAME" => "[::1]"} = env.("/env", [{"Host", "[::1]"}])
        assert %{"SERVER_NAME" => "h", "SERVER_PORT" => own} = env.("/env", [{"Host", "h"}])
        assert own == Integer.to_string(port)

        {head, "ok"} = get.("/headers", [{"Host", "h"}])
        assert head =~ ~r/^x-empty: ?\r$/m
        assert head =~ "x-lines: a\r\nx-lines: b\r\n" and head =~ "x-list: 1\r\nx-list: 2\r\n" and head =~ "x-sym: 3"
        assert head =~ "x-safe: safe" and head =~ "x-own: shown"
        refute head =~ "x-nil"
        assert {_, "<b>"} = get.("/safe", [{"Host", "h"}])
        assert {_, "shown"} = get.("/own", [{"Host", "h"}])

        assert {"HTTP/1.1 202" <> rest, "éb"} = get.("/pairs", [{"Host", "h"}])
        assert rest =~ "x-a: 1\r\nx-a: 2"
        assert {"HTTP/1.1 204" <> _, ""} = get.("/none", [{"Host", "h"}])
        assert {"HTTP/1.1 500" <> _, _} = get.("/broken", [{"Host", "h"}])
        get.("/none", [{"Host", "h"}])

        # (a body is closed when it has failed too)
        send(self(), {:out, Task.await(task, 60_000)})
      end)

    assert_received {:out, "closed\nclosed\n"}
    assert log =~ "broken body"
  end

  # (the Nokogiri and stdlib shim fixtures run with every other: rubeam_test.exs)

  test "strings are UTF-8; other encodings convert at the boundary like CRuby" do
    out = capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/encoding.rb", %{mode: :compile, load_path: []}) end)
    assert out == File.read!("test/fixtures/encoding.out")
  end

  test "encoding follows ZRuby's rules where they differ from CRuby" do
    out = capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/encoding_zruby.rb", %{mode: :compile, load_path: []}) end)
    assert out == File.read!("test/fixtures/encoding_zruby.out")
  end

  test "__native__ only reaches registered native modules" do
    out = capture_io(fn -> RuBEAM.CLI.run_file("test/fixtures/native_guard.rb", %{mode: :compile, load_path: []}) end)
    assert out == "NameError\nNoMethodError\n"
  end

  for {how, src} <- [
        def: "class Integer\n  def +(o) = 15\nend",
        alias_method: "class Array\n  alias_method :size, :first\nend",
        prepend: "module M\n  def ==(o) = true\nend\nclass String\n  prepend M\nend",
        define_method: "Float.define_method(:<) { |o| true }"
      ] do
    test "a basic operation of a core class can't be redefined: #{how}" do
      {_, err} = run_source(unquote(src) <> "\np 1 + 2\n")
      assert err =~ ~r/can't redefine \w+#\S+: compiled code does it inline \(RuntimeError\)/
    end
  end

  for {how, src} <- [
        def: "class Object\n  def nil? = true\nend",
        kernel: "module Kernel\n  def is_a?(k) = true\nend",
        comparable: "module Comparable\n  def <(o) = true\nend",
        include: "module M\n  def frozen? = false\nend\nclass Object\n  include M\nend",
        define_method: "Object.define_method(:tap) { 1 }"
      ] do
    test "what core classes inherit can't be redefined for them: #{how}" do
      {_, err} = run_source(unquote(src) <> "\np 1\n")
      assert err =~ ~r/can't redefine \w+#\S+: core classes inherit it.*\(RuntimeError\)/
    end
  end

  test "a class of the program's own can define what every object has" do
    {out, _} = run_source("module M\n  def inspect = \"m\"\nend\nclass A\n  include M\n  def nil? = true\n  def ==(o) = true\nend\nclass Object\n  def shout = 1\nend\np A.new, A.new.nil?, A.new == 2, 1.shout\n")
    assert out == "m\ntrue\ntrue\n1\n"
  end

  for {how, src} <- [
        def: "class Foo\n  def self.==(o) = true\nend",
        define_singleton_method: "class Foo; end\nFoo.define_singleton_method(:equal?) { |o| true }",
        module: "class Module\n  def !=(o) = true\nend",
        any_class: "class K\n  def equal?(o) = true\nend",
        define_method: "class K; end\nK.define_method(:equal?) { |o| true }"
      ] do
    test "a class is equal only to itself: #{how}" do
      {_, err} = run_source(unquote(src) <> "\np 1\n")
      assert err =~ ~r/can't redefine \S+: compiled code does it inline \(RuntimeError\)/
    end
  end

  # (compiled only: the interpreter can't subclass Hash)
  test "calls on classes: Const === x, ==, a class's own [] that may mutate, new without initialize" do
    {out, _} =
      run_source(~S"""
      class Box < Hash; end
      class Err < StandardError; end
      class Plain; attr_reader :a; end
      class Reg
        def self.[](k) = (@h ||= {})[k]
        def self.[]=(k, v)
          (@h ||= {})[k] = v
        end
      end
      def kinds(x) = [Symbol === x, Hash === x, String === x, Plain === x, Integer === x]
      p kinds(:a), kinds({}), kinds(Box.new), kinds("s"), kinds(Plain.new), kinds(nil)
      ks = [Plain, Box, Plain]
      p ks[0] == ks[2], ks[0] == ks[1], ks[0] != ks[1], ks[0].equal?(ks[2]), ks[0] == 1
      Reg[:x] = 5
      p Reg[:x], Reg[:y]
      k = ks.first
      p k.new.a, Err.new.message, Err.new("m").message
      """)

    assert out ==
             "[true, false, false, false, false]\n[false, true, false, false, false]\n[false, true, false, false, false]\n" <>
               "[false, false, true, false, false]\n[false, false, false, true, false]\n[false, false, false, false, false]\n" <>
               "true\nfalse\ntrue\ntrue\nfalse\n5\nnil\nnil\n\"Err\"\n\"m\"\n"
  end

  test "super between extended modules and from a class's own method; an alias of an attr_reader named like a class method" do
    {out, _} =
      run_source(~S"""
      module R
        def mfh(a) = a.map { |x| x.to_s }
      end
      module CM2
        def mfh(a) = super(a + [:z])
      end
      class B
        extend R
        extend CM2
      end
      class C
        class << self
          include R
          def helper(*args) = mfh(args)
        end
        class << self
          def mfh(a) = super(a + [:y])
        end
      end
      class TP
        attr_reader :virtual
        def self.virtual(x) = "s#{x}"
        def initialize(v) = @virtual = v
        alias :to_s :virtual
      end
      p B.mfh([:a]), C.helper(:c), TP.new("t").to_s, "#{TP.new("u")}"
      """)

    assert out == "[\"a\", \"z\"]\n[\"c\", \"y\"]\n\"t\"\n\"u\"\n"
  end

  test "other core methods can be redefined, and an included module's don't replace the core's" do
    {out, _} =
      run_source("""
      module M
        def +(o) = 15
      end
      class Integer
        include M
        def succ = 7
      end
      module Own
        class Integer
          def +(o) = 16
        end
      end
      p 1 + 2, 1.succ, Own::Integer.new + 2
      """)

    assert out == "3\n7\n16\n"
  end

  test "x[k], x.size, x.key?(k), x.empty? where some [] memoizes: Hash and Array read, objects still rebind" do
    {out, _} =
      run_source("""
      class Memo
        def initialize = (@c = {})
        def [](k) = (@c[k] ||= k.to_s * 2)
        def size = @c.size
      end
      class Box
        def initialize(h, a, m) = (@h = h; @a = a; @m = m)
        def all(k, i) = [@h[k], @a[i], @a[-1], @a[9], @h.key?(k), @h.size, @a.size, @a.empty?, @h.empty?, @h.include?(k)]
        def mem(k) = [@m[k], @m.size]
      end
      b = Box.new({a: 1, "b" => 2}, [10, 20, 30], Memo.new)
      p b.all(:a, 0), b.all("b", 2), b.mem(:x), b.mem(:y)
      m = Memo.new
      m[:z]
      p m.size
      """)

    assert out == ~s([1, 10, 30, nil, true, 2, 3, false, false, true]\n[2, 30, 30, nil, true, 2, 3, false, false, true]\n["xx", 1]\n["yy", 2]\n1\n)
  end

  test "a call on an ivar whose every assigned class reads compiles as a read, and says so if something set it another way" do
    {out, _} =
      run_source("""
      class Bag
        def initialize = (@h = {})
        def add(x) = (@h[x] = true; self)
        def include?(x) = @h.key?(x)
      end
      class Other
        def include?(x) = (@seen = x; true)
      end
      class Mimes
        def initialize(xs) = (@set = Bag.new; xs.each { |x| @set.add(x) })
        def all?(ys) = ys.all? { |y| @set.include?(y) }
      end
      m = Mimes.new([:a, :b])
      p m.all?([:a, :b]), m.all?([:a, :c]), Other.new.include?(1)
      n = "set"
      m.instance_variable_set("@\#{n}", Other.new)
      begin
        m.all?([:a])
      rescue => e
        p e.message.include?("compiled as a read")
      end
      """)

    assert out == "true\nfalse\ntrue\ntrue\n"
  end

  test "RBS comments type parameters and instance variables: calls through them compile as reads" do
    {out, _} =
      run_source("""
      class Table
        attr_reader :types #: Array[String]
        def initialize(types) = (@types = types)
        def at(i) = @types[i]
      end
      class Memo
        def initialize = (@c = {})
        def at(i) = (@c[i] ||= 1)
      end
      class Ctx
        #: (Array[String], Table) -> void
        def initialize(names, table)
          @names = names
          @types = table.types
          @table = table
        end

        def type_at(i) = @types[i]
        def tab(i) = @table.at(i)
        #: (Table, Integer) -> untyped
        def through(t, i) = t.at(i)
      end
      c = Ctx.new(%w(a b), Table.new(%w(x y)))
      p [c.type_at(1), c.tab(0), c.through(Table.new(%w(z)), 0)]
      begin
        c.through(Memo.new, 0)
      rescue TypeError => e
        puts e.message
      end
      """)

    assert out == "[\"y\", \"x\", \"z\"]\nthrough expects (Table, Integer) -> untyped, got (Memo, Integer)\n"
  end

  test "self in a core class's methods and constants assigned literals are typed: calls on them are reads" do
    {out, _} =
      run_source("""
      class Memo
        def initialize = (@c = nil)
        def empty? = (@c ||= true)
        def match?(x) = (@c ||= x; true)
      end
      class String
        SPACES = /\\A\\s*\\z/
        def my_blank? = empty? || SPACES.match?(self)
      end
      class Array
        def second_or_nil = size > 1 ? self[1] : nil
      end
      p ["".my_blank?, "  ".my_blank?, "a".my_blank?, [1, 2].second_or_nil, [1].second_or_nil, Memo.new.empty?]
      """)

    assert out == "[true, true, false, 2, nil, true]\n"
  end

  test "a ! method mutates as the program defines it; one nobody defines goes to method_missing, which may change the receiver" do
    {out, _} =
      run_source(~S"""
      class Counter
        def initialize = (@n = 0; @log = [])
        attr_reader :n, :log
        def bump! = (@n += 1)
        def peek! = @n * 10
        def method_missing(name, *args)
          name.end_with?("!") ? (@log << name) : super
        end
        def respond_to_missing?(name, all = false) = name.end_with?("!") || super
      end
      c = Counter.new
      c.bump!
      c.bump!
      p c.peek!, c.n
      c.reset!
      [1].each { c.bump! }
      p c.n, c.log
      """)

    assert out == "20\n2\n3\n[:reset!]\n"
  end

  test "a method that reassigns its parameter hands the caller back the object it passed, though another class's method of the name changes its argument" do
    {out, _} =
      run_source(~S"""
      class Other
        def build(a, b = []) = (a << 1; b << 2; nil)
      end
      class Mine
        def build(a, b = [:d])
          a = {wrapped: a} if a.is_a?(Array)
          b = b + [:x]
          [a, b]
        end
      end
      x = [0]
      y = [5]
      p Mine.new.build(x, y), x, y
      p Mine.new.build(x), x
      o = [0]
      Other.new.build(o, y)
      p o, y
      2.times { p Mine.new.build(x).first.class }
      """)

    assert out == "[{wrapped: [0]}, [5, :x]]\n[0]\n[5]\n[{wrapped: [0]}, [:d, :x]]\n[0]\n[0, 1]\n[5, 2]\nHash\nHash\n"
  end

  test "a class method's @h[k] ||= v memoizes, in threads and blocks too; St[k] op= on a class calls its [] and []=" do
    {out, _} =
      run_source(~S"""
      class Store
        @s = {}
        @lock = Mutex.new
        def self.get(k, &b) = (@s[k] ||= b.call)
        def self.locked(k, &b) = @lock.synchronize { @s[k] ||= b.call }
        def self.all = @s
      end
      class St
        def self.[](k) = (@h ||= {})[k]
        def self.[]=(k, v)
          (@h ||= {})[k] = v
        end
      end
      2.times { Thread.new { Store.get(:a) { puts "built a"; 1 } }.join }
      2.times { Store.locked(:b) { puts "built b"; 2 } }
      p Store.get(:a) { 3 }, Store.all
      p(St[:n] ||= 1, St[:n] ||= 2, St[:n] += 5, St[:m] = 7, St[:m])
      class Box
        attr_reader :v
        def initialize(v = 0) = (@v = v)
      end
      p Box.new(4).v, Array.new(2, :q), Hash.new(7)[:z]
      """)

    assert out == "built a\nbuilt b\n1\n{a: 1, b: 2}\n1\n1\n6\n7\n7\n4\n[:q, :q]\n7\n"
  end

  test "an escaping block changing an ivar's value through a call raises instead of losing the change" do
    out =
      err(~S"""
      class B
        def initialize = (@h = {})
        def getter = ->(k) { @h[k] ||= k * 2 }
      end
      g = B.new.getter
      g.call(1)
      """)

    assert out =~ "can't assign @h here: a block holds a copy of self"
  end

  test "a class held in a variable calls the class methods the program defines directly" do
    {out, _} =
      run_source(~S"""
      class A
        def self.kind = :a
        def self.twice(x) = [kind, x * 2]
      end
      class B < A
        def self.kind = :b
      end
      class C; end
      def kinds(k) = k.kind
      [A, B].each { |k| p k.kind, k.twice(3) }
      p kinds(A), kinds(B)
      k = Integer
      p k.sqrt(16)
      c = C
      begin
        c.kind
      rescue NoMethodError => e
        p e.class
      end
      """)

    assert out == ":a\n[:a, 6]\n:b\n[:b, 6]\n:a\n:b\n4\nNoMethodError\n"
  end

  test "a class held in a variable calls its own method of a name that mutates elsewhere" do
    {out, _} =
      run_source(~S"""
      class Store
        attr_reader :items
        def initialize = @items = []
        def load(x)
          @items << x
          self
        end
      end
      class Model
        def self.load(x) = [:class, x]
      end
      class Sub < Model; end
      def load_into(k, x) = k.load(x)
      p load_into(Model, 1), load_into(Sub, 2)
      s = Store.new
      load_into(s, 3)
      p s.items
      k = Sub
      p k.load(4), k
      """)

    assert out == "[:class, 1]\n[:class, 2]\n[3]\n[:class, 4]\nSub\n"
  end

  test "a program's method of a name a core class mutates with adds to what the core's does" do
    {out, _} =
      run_source(~S"""
      class Bag
        def push(a, b = [], c = [])
          a << 1
          b << 2
          c << 3
          self
        end
      end
      def add(list, x) = list.push(x)
      def add2(list, x, y) = list.push(x, y)
      v = [:v]
      w = "w"
      l = []
      add(l, v)
      add2(l, w, v)
      p l, v, w
      x, y, z = [], [], []
      Bag.new.push(x, y, z)
      p x, y, z
      """)

    assert out == "[[:v], \"w\", [:v]]\n[:v]\n\"w\"\n[1]\n[2]\n[3]\n"
  end

  test "Memo keeps values by value, and nothing with identity" do
    {out, _} =
      run_source(~S"""
      Node = Struct.new(:op, :kids)
      __native__(:Memo, :put, :t, [Node.new(:sel, [1, "a"])], "SQL")
      p __native__(:Memo, :get, :t, [Node.new(:sel, [1, "a"])])
      p __native__(:Memo, :get, :t, [Node.new(:sel, [1, "b"])])
      __native__(:Memo, :put, :t, [:f, -> { 1 }], "no")
      p __native__(:Memo, :get, :t, [:f, -> { 1 }])
      """)

    assert out == "\"SQL\"\n:__missing__\n:__missing__\n"
  end

  test "Memo keeps a few answers of a version, and drops them for more of them or the next one's" do
    {out, _} =
      run_source(~S"""
      def kept(name, version) = (1..5).select { |i| __native__(:Memo, :get_few, name, version, [i]) != :__missing__ }
      def keep(name, version) = (1..5).each { |i| __native__(:Memo, :put_few, name, version, [i], false, 3) }
      keep([:w, :en], 1)
      keep([:w, :fr], 7)
      p kept([:w, :en], 1), kept([:w, :fr], 7), kept([:w, :en], 2)
      Thread.new { keep([:w, :en], 2) }.join
      p kept([:w, :en], 1), kept([:w, :en], 2), kept([:w, :fr], 7)
      """)

    assert out == "[4, 5]\n[4, 5]\n[]\n[]\n[4, 5]\n[4, 5]\n"
  end

  test "self.x op= v writes through the setter to self" do
    {out, _} =
      run_source(~S"""
      class R
        def initialize; @values = {}; end
        def sel; @values.fetch(:sel, []); end
        def sel=(v); @values[:sel] = v; end
        def add(f)
          self.sel |= f
          self.sel += [:z]
          self
        end
        attr_reader :values
      end
      p R.new.add([:a]).values
      """)

    assert out == "{sel: [:a, :z]}\n"
  end

  test "alias_method in a later reopening of a module sees the earlier one's methods" do
    {out, _} =
      run_source(~S"""
      module M
        def f(x) = x + 1
      end
      class A; include M; end
      module M
        alias_method :__old_f, :f
        def f(x) = __old_f(x) * 10
      end
      p A.new.f(1), A.new.__old_f(1)
      """)

    assert out == "20\n2\n"
  end

  test "zip with a block yields each tuple and returns nil" do
    {out, _} =
      run_source(~S"""
      def g(xs, ys)
        chain = []
        r = xs.zip(ys) { |x, y| chain << x + y }
        [r, chain]
      end
      p g([1, 2], [3, 4])
      """)

    assert out == "[nil, [4, 6]]\n"
  end

  test "NameError#name: the missing constant or method" do
    {out, _} =
      run_source(~S"""
      class Post; end
      begin
        Object.const_get("Post::Author")
      rescue NameError => e
        p e.name
      end
      begin
        1.frob
      rescue NoMethodError => e
        p e.name
      end
      p NameError.new("x", :Foo).name
      """)

    assert out == ":Author\n:frob\n:Foo\n"
  end

  test "a changed argument read through a reader goes back to it when arguments are hoisted" do
    {out, _} =
      run_source(~S"""
      class Src
        attr_accessor :right
        def initialize; @right = []; end
      end
      class M
        def initialize; @src = Src.new; end
        def join_sources = @src.right
        def __back_join_sources=(j)
          @src.right = j
        end
        # (changes self in some class: an argument calling it rebinds m)
        def touch! = @t = 1
        attr_reader :src
      end
      class B
        def build(m, al)
          add(m.join_sources, al)
          m
        end
        def add(js, a = nil)
          a << 1 if a
          js.concat([:a])
          js
        end
      end
      class Other
        def join_sources = (@x = 1)
      end
      p B.new.build(M.new, []).src.right
      """)

    assert out == "[:a]\n"
  end

  test "a block with super, yielded by a method that changes self after it: both changes stay" do
    {out, _} =
      run_source(~S"""
      class Base
        def create_rec
          @id = 5
          true
        end
      end
      class R < Base
        def initialize; @id = nil; @after = false; end
        attr_reader :id, :after
        def ac = @after = true
        def run_cb(&block)
          state = seq({ v: nil }, &block)
          state[:v]
        end
        def seq(state, &block)
          s = state.merge(v: yield)
          send(:ac)
          s
        end
        def create_rec
          run_cb { super }
        end
      end
      r = R.new
      r.create_rec
      p [r.id, r.after]
      """)

    assert out == "[5, true]\n"
  end

  test "a class method's self call that may change its argument goes to self's own override" do
    {out, _} =
      run_source(~S"""
      class A
        def self.valid(o)
          o << :seen
          [:a]
        end
        def self.validate(o) = valid(o)
        private_class_method :valid
      end
      class B < A
        def self.valid(o) = super + [:b]
        private_class_method :valid
      end
      o = []
      p B.validate(o), o
      """)

    assert out == "[:a, :b]\n[:seen]\n"
  end

  test "a bang chain on a variable changes the variable: a.map! { }.flatten!" do
    {out, _} =
      run_source(~S"""
      a = [[1], 2]
      r = a.map! { |x| x }.flatten!
      p a, r
      """)

    assert out == "[1, 2]\n[1, 2]\n"
  end

  test "public_instance_methods counts a module's aliases" do
    {out, _} =
      run_source(~S"""
      module Q
        def left_outer_joins = 1
        alias left_joins left_outer_joins
      end
      p Q.public_instance_methods(false).sort
      """)

    assert out == "[:left_joins, :left_outer_joins]\n"
  end

  test "autoload? answers nil: autoloads are loaded with the program" do
    {out, _} =
      run_source(~S"""
      module Handlers
        class Erb; end
      end
      p Handlers.autoload?(:Herb), Handlers::Erb.autoload?(:X)
      """)

    assert out == "nil\nnil\n"
  end

  test "a core method's name on an object of a class without it: the builtin, unless one was defined at run time" do
    {out, _} =
      run_source(~S"""
      class Defines
        def nil? = :defines
      end
      class Later; end
      class Evald; end
      class Sub < Later; end
      Evald.class_eval "def nil? = :evald"
      Later.define_method(:nil?) { :later }

      module M
        def frozen? = :m
      end
      class Plain; end
      xs = [Defines.new, Later.new, Sub.new, Evald.new, Plain.new, nil, 1]
      p xs.map { |x| x.nil? }
      p Plain.new.frozen?
      class Builder
        def self.build = :class_build
        attr_writer :w
        def w = @w
      end
      class Other2
        def build = :inst_build
      end
      k = [Builder].first
      p k.build
      b = [Builder.new].first
      b.w = 3
      p b.w
      p Process.clock_gettime(Process::CLOCK_MONOTONIC).is_a?(Float)
      """)

    assert out == "[:defines, :later, :later, :evald, false, true, false]\nfalse\n:class_build\n3\ntrue\n"
  end

  test "fetch with a default, key? and size on core values, and equal?, are inline and answer as CRuby does" do
    {out, _} =
      run_source(~S"""
      class Cache
        def initialize = @h = {}
        def fetch(k, d) = (@h[k] = d)
      end
      Cache.new.fetch(1, 2)
      class Row
        def initialize(vals, h)
          @vals = vals
          @h = h
        end
        def at(i) = @vals.fetch(i, :none)
        def get(k) = @h.fetch(k, :none)
        def has?(k) = @h.key?(k)
        def n = @h.size
      end
      def at(a, i) = a.fetch(i, :d)
      def get(h, k) = h.fetch(k, :d)
      r = Row.new([1, nil, 3], {a: nil, b: 2})
      p [r.at(0), r.at(1), r.at(-1), r.at(-4), r.at(3), r.get(:a), r.get(:b), r.get(:c), r.has?(:a), r.has?(:z), r.n]
      p [at([1, nil], 1), at([1], 5), at([1, 2], -2), get({x: nil}, :x), get({}, :x), get({"k" => 1}, "k")]
      o = Object.new
      p [o.equal?(o), o.equal?(Object.new), 1.equal?(1), 1.equal?(1.0), :a.equal?(:a), nil.equal?(nil)]
      begin
        [].fetch(3)
      rescue IndexError => e
        p e.class
      end
      """)

    assert out ==
             "[1, nil, 3, :none, :none, nil, 2, :none, true, false, 2]\n[nil, :d, 1, nil, :d, 1]\n" <>
               "[true, false, true, false, true, true]\nIndexError\n"
  end

  test "a constant changed through a method of a user's class keeps the change; split yields to a block; **opts keeps its order" do
    {out, _} =
      run_source("""
      class Box
        def initialize = @v = 1
        def v = @v
        def v=(x)
          @v = x
        end
        def select!(&b) = self
      end
      B = Box.new
      B.v = 5
      p B.v
      P = { "a" => 1, "c" => 2 }
      P.select! { |n, _| n == "a" }
      p P
      module M
        S = %w(a).to_set
        S.merge(%w(b c))
      end
      p M::S.size
      t = []
      r = "x y".split(" ") { |w| t << w }
      p [t, r]
      def kw(**o) = o
      p kw("s" => 1, a: 2, "t" => 3)
      """)

    assert out == "5\n{\"a\" => 1}\n3\n[[\"x\", \"y\"], \"x y\"]\n{\"s\" => 1, a: 2, \"t\" => 3}\n"
  end

  test "respond_to? with a symbol: private methods, respond_to_missing?, a class's own respond_to?, a method defined later" do
    {out, _} =
      run_source("""
      class A
        def pub = 1
        private def priv = 2
      end
      class B
        def respond_to_missing?(n, p = false) = n.to_s.start_with?("dyn_")
      end
      class C
        def respond_to?(n, p = false) = n == :magic
      end
      class D; end
      a, b, c, d = A.new, B.new, C.new, D.new
      p a.respond_to?(:pub), a.respond_to?(:priv), a.respond_to?(:nope), a.respond_to?(:inspect)
      p b.respond_to?(:dyn_x), b.respond_to?(:other), c.respond_to?(:magic), c.respond_to?(:inspect)
      p d.respond_to?(:later)
      D.define_method(:later) { 3 }
      p d.respond_to?(:later), 1.respond_to?(:+), "s".respond_to?(:upcase), nil.respond_to?(:zzz)
      """)

    assert out == "true\nfalse\nfalse\ntrue\ntrue\nfalse\ntrue\nfalse\nfalse\ntrue\ntrue\ntrue\nfalse\n"
  end

  test "break out of a block given to a method whose name mutates gives the break's value" do
    {out, _} =
      run_source("""
      class Q
        def each_match(xs)
          xs.each { |x| yield x }
          false
        end
      end
      class W
        def initialize = @n = 0
        def each_match = @n += 1
      end
      q = Q.new
      p q.each_match([1, 2, 3]) { |x| break x * 10 if x == 2 }
      p q.each_match([1]) { break }
      p q.each_match([1]) { }
      a = [5]
      v = q.each_match(a) { |x| break [x, a.size] }
      p v
      """)

    assert out == "20\nnil\nfalse\n[5, 1]\n"
  end

  test "redefining a compiled class method at run time raises, on its class and on one that inherits it; a new name is fine" do
    {out, _} =
      run_source("""
      class A
        def self.x = 1
        def self.via = x
      end
      class B < A; end
      module M; def m = 1; end
      class C; extend M; end
      def redefine(k, name)
        k.define_singleton_method(name) { 2 }
        "defined"
      rescue NotImplementedError => e
        e.message[0, 26]
      end
      puts redefine(A, :x), redefine(B, :x), redefine(C, :m), redefine(B, :fresh)
      p B.fresh, B.via
      """)

    assert out == "A.x is defined at run time\nB.x is defined at run time\nC.m is defined at run time\ndefined\n2\n1\n"
  end

  test "Class.new(Base).new is one class however often it runs, and raises where that would show" do
    out =
      run_source("""
      class Base
        class << self
          attr_accessor :setting
        end
        def initialize(value = 0) = self.class.setting = value
      end
      class Under < Base; end
      class Plain; end
      class Keeps
        def under = @under ||= Class.new(Under).new
        def plain = @plain ||= Class.new(Plain).new
        def self.once = @once ||= Class.new(Under).new
      end
      def raises
        yield
      rescue NotImplementedError => e
        e.message[/a class while.*?\\)\\)/]
      end
      p Keeps.new.plain.is_a?(Plain), Keeps.once.is_a?(Under), Class.new(Plain).new.is_a?(Plain)
      class Told
        def self.inherited(child) = puts("told too early")
      end
      p raises { Keeps.new.under }, raises { Class.new(Under).new(1) }, raises { Class.new(Told).new }
      """)

    message = inspect("a class while the program runs (Class.new(Under))")
    assert {"true\ntrue\ntrue\n#{message}\n#{message}\n#{String.replace(message, "Under", "Told")}\n", ""} == out
  end

  test "Class.new(Base).new raises when a module gives Base's class something to keep" do
    out =
      run_source("""
      module Settings
        def setting=(value)
          @setting = value
        end
        def setting = @setting
      end
      module Quiet
        def hello = "hello"
      end
      class Extended
        extend Settings
      end
      class Later; end
      Later.extend(Settings)
      module Hooked
        def self.included(base) = base.extend(ClassMethods)
        module ClassMethods
          include Settings
        end
      end
      class Including
        include Hooked
      end
      class Under < Including; end
      class Greets
        extend Quiet
        include Comparable
      end
      def raises
        yield.class.superclass
      rescue NotImplementedError
        :raises
      end
      p raises { Class.new(Extended).new }, raises { Class.new(Later).new }, raises { Class.new(Under).new }, raises { Class.new(Greets).new }
      """)

    assert {":raises\n:raises\n:raises\nGreets\n", ""} == out
  end

  test "respond_to? on core values: core tables, the program's reopenings, private methods, a method defined at run time" do
    {out, _} =
      run_source("""
      class String
        def shout = upcase + "!"
        private def whisper = downcase
      end
      class Object
        def everywhere = 1
      end
      module Extra
        def extra = 2
      end
      def check(v) = [v.respond_to?(:to_str), v.respond_to?(:shout), v.respond_to?(:whisper), v.respond_to?(:each), v.respond_to?(:to_ary), v.respond_to?(:inspect), v.respond_to?(:later), v.respond_to?(:puts)]
      [ "s", [1], { a: 1 }, 1, 1.5, :sym, nil, true, false ].each { |v| p check(v) }
      String.define_method(:later) { 3 }
      p check("s")
      """)

    assert out == "[true, true, false, false, false, true, false, false]\n[false, false, false, true, true, true, false, false]\n[false, false, false, true, false, true, false, false]\n[false, false, false, false, false, true, false, false]\n[false, false, false, false, false, true, false, false]\n[false, false, false, false, false, true, false, false]\n[false, false, false, false, false, true, false, false]\n[false, false, false, false, false, true, false, false]\n[false, false, false, false, false, true, false, false]\n[true, true, false, false, false, true, true, false]\n"
  end

  test "a mutating call through a reader of a constant goes back through the class's writer" do
    {out, _} =
      run_source("""
      class Rep
        def initialize = @subs = []
        def subscribe(x) = @subs << x
        def size = @subs.size
      end
      module Top
        @rep = Rep.new
        singleton_class.attr_accessor :rep
      end
      module Top2
        @rep = Rep.new
        class << self
          attr_accessor :rep
        end
      end
      Top.rep.subscribe(1)
      Top2.rep.subscribe(1)
      Top2.rep.subscribe(2)
      LIST = Rep.new
      def add_to_list = LIST.subscribe(3)
      add_to_list
      p [Top.rep.size, Top2.rep.size, LIST.size]
      """)

    assert out == "[1, 2, 1]\n"
  end

  test "an element made with ||= and then changed stays in its collection, Thread.current's too" do
    {out, _} =
      run_source("""
      h = {}
      (h[:a] ||= []) << 1
      (h[:a] ||= []) << 2
      (Thread.current[:evs] ||= []) << 3
      Thread.current[:evs] << 4
      class Reg
        def initialize = @h = {}
        def add(k, v) = (@h[k] ||= []) << v
        def h = @h
      end
      r = Reg.new
      r.add(:x, 5)
      r.add(:x, 6)
      p h, Thread.current[:evs], r.h
      """)

    assert out == "{a: [1, 2]}\n[3, 4]\n{x: [5, 6]}\n"
  end

  test "a bare super passes the parameters as they are when it's called" do
    {out, _} =
      run_source("""
      class A
        def initialize(input, props = {}) = (p [input, props])
        def m(a, b = 1, *r, k: 2) = [a, b, r, k]
      end
      class B < A
        def initialize(input, properties = {})
          properties = Hash[properties]
          properties[:x] ||= 1
          super
        end
        def m(a, b = 1, *r, k: 2)
          a = a * 10
          r = r + [0]
          k = 9
          super
        end
      end
      B.new("in", y: 2)
      p B.new("z").m(1, 2, 3)
      """)

    assert out == "[\"in\", {y: 2, x: 1}]\n[\"z\", {x: 1}]\n[10, 2, [3, 0], 9]\n"
  end

  test "a method defined on a core class at run time is called on core values, by name, send and method" do
    {out, _} =
      run_source("""
      class Foo; end
      Foo.class_eval { define_method(:me) { self.class } }
      String.define_method(:shout) { upcase + "!" }
      Array.class_eval { define_method(:second) { self[1] } }
      Hash.define_method(:first_key) { keys.first }
      Integer.define_method(:dbl) { self * 2 }
      p Foo.new.me, "a".shout, [5, 6].second, [5, 6].public_send(:second), [5, 6].method(:second).call
      p({a: 1}.first_key, 3.dbl, 3.send(:dbl), [1].respond_to?(:shout))
      """)

    assert out == "Foo\n\"A!\"\n6\n6\n6\n:a\n6\n6\nfalse\n"
  end

  test "a bare super() in a Hash subclass, class methods of core classes, and calls on objects of unknown class" do
    {out, _} =
      run_source("""
      class Opts < Hash
        def initialize(c = nil)
          c.nil? ? super() : super(c)
        end
      end
      o = Opts.new
      o[:a] = 1
      class Counter
        def initialize = @n = 0
        def bump(by) = @n += by
        def n = @n
      end
      def twice(c) = (c.bump(1); c.bump(2); c)
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      x = [1, 2].sum.to_s.dup
      p o, Opts.new.size, twice(Counter.new).n, t.is_a?(Float), x.upcase
      """)

    assert out == "{a: 1}\n0\n3\ntrue\n\"3\"\n"
  end

  test "a method a core class gets at run time is found where the name takes the mutating protocol" do
    # (Fake#none? changes self, so every `v.none?` hands back its receiver)
    {out, _} =
      run_source("""
      class Fake
        def initialize = @n = 0
        def none? = (@n += 1; true)
      end
      def nn(v) = v.none?
      p nn([1]), nn(Fake.new), {a: 1}.has_value?(1)
      Array.define_method(:none?) { "redefined" }
      p nn([1])
      """)

    assert out == "false\ntrue\ntrue\n\"redefined\"\n"
  end

  test "a String subclass's instance as the argument of String#+ and <=> (SafeBuffer into Rack::ETag's digest)" do
    {out, _} =
      run_source("""
      class S < String; end
      s = S.new("x")
      p "a" + s, ("a" + s).class, "a" <=> s
      """)

    assert out == "\"ax\"\nString\n-1\n"
  end

  test "a block's arity and parameters, as a Proc (Rails picks a notification subscriber's kind by them)" do
    {out, _} =
      run_source("""
      def m(&blk) = blk
      a = m { |e| e }
      d = m { |a, b = 1, *r, k:, **o, &bl| a }
      p a.arity, a.parameters, d.arity, d.parameters, m { }.arity, m { |(x, y), z| x }.arity
      """)

    assert out ==
             "1\n[[:opt, :e]]\n-3\n[[:opt, :a], [:opt, :b], [:rest, :r], [:keyreq, :k], [:keyrest, :o], [:block, :bl]]\n0\n2\n"
  end

  test "attr_accessor writers, compiled: an override in a subclass, public_send, a write through an argument" do
    {out, _} =
      run_source("""
      class A
        attr_accessor :x, :y
      end
      class B < A
        def y=(v)
          @y = v * 10
        end
      end
      a = A.new
      r = (a.y = 7)
      b = B.new
      b.y = 2
      b.x = 3
      def set(o) = (o.x = 42; o)
      p a.y, r, b.y, b.x, a.public_send(:x=, 9), a.x, set(A.new).x
      """)

    assert out == "7\n7\n20\n3\n9\n9\n42\n"
  end

  defp run_source(src) do
    path = Path.join(System.tmp_dir!(), "rubeam_#{System.unique_integer([:positive])}.rb")
    File.write!(path, src)
    on_exit(fn -> File.rm(path) end)
    ExUnit.CaptureIO.with_io(:stderr, fn -> capture_io(fn -> RuBEAM.CLI.run_file(path, %{mode: :compile, load_path: []}) end) end)
  end
end
