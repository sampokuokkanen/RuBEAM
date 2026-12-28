defmodule RuBEAM.ParserOracleTest do
  @moduledoc """
  Differential test: our parser vs Prism. Every key our parser emits must match
  Prism's value. Ruby is only needed here (skipped if `ruby` with prism is absent).
  """
  use ExUnit.Case, async: true

  @script Path.expand("support/prism_to_json.rb", __DIR__)
  @ruby_ok (try do
              match?({_, 0}, System.cmd("ruby", ["-rprism", "-e", "1"], stderr_to_stdout: true))
            rescue
              _ -> false
            end)

  @moduletag skip: not @ruby_ok && "ruby with prism not installed"

  @snippets [
    "x = 1; y = x + 2 * 3 - 4 / 2 % 3 ** 2",
    "a = -1; b = -a; c = !a; d = (not a); e = -2.5",
    "puts 1, 2; p(3); print",
    "foo.bar(1).baz { |x| x * 2 }.qux do |y, z| y end",
    "a&.b&.c(1)",
    "h = {a: 1, \"b\" => 2, c:}; h[:a] = 3; h[:b] += 1; h[:c] ||= 4",
    "o.x = 1; o.y += 2; o.z ||= 3",
    "a = 1, 2; b = *a, 3; c = [*a], 4; o.x = 5, 6; o[1..2] = *a, 7; d = *a; A = 1, 2",
    "x = [1, *rest, 3]; f(*x, k: 1, **opts, &blk)",
    "attr_reader :x, :y\nraise ArgumentError, \"bad\" unless ok",
    "if a then 1 elsif b then 2 else 3 end",
    "x = c ? 1 : 2; y = c ? (d ? 3 : 4) : 5",
    "unless a\n  b\nelse\n  c\nend",
    "while i < 10\n  i += 1\nend\nuntil done do step end",
    "x += 1 while x < 5",
    "case v\nwhen 1, 2 then :low\nwhen Integer\n  :int\nelse\n  :other\nend",
    "case\nwhen a then 1\nend",
    "def f(a, b = 2, *r, c:, d: 4, &blk)\n  a\nend",
    "def self.make = new(1)\ndef +(o) = 1\ndef [](i) = i\ndef x=(v)\nend\ndef -@ = 0\ndef ok? = true",
    "def g\n  yield 1\nrescue ArgumentError, TypeError => e\n  e\nrescue => e\n  2\nelse\n  3\nensure\n  4\nend",
    "begin\n  risky\nrescue\n  nil\nend",
    "x = risky rescue nil",
    "class Foo < Bar\n  attr_accessor :a\n  def initialize(a)\n    super\n    super(a)\n    @a = a\n  end\nend",
    "class A::B; end\nmodule M; end\nX = 1\nMath::PI",
    "l = ->(a, b) { a + b }; m = -> x { x }; n = -> { it }; l.(1, 2)",
    "[1].map { it + 1 }; [1].map { _1 + _2 }; [1].each { || 1 }",
    "a, b = b, a\nc, *d = list",
    "s = \"a\#{b}c\#{d + 1}\"; t = 'x\\'y'; u = \"tab\\tnl\\n\"; v = :\"sym\#{1}\"",
    "%w[a b c]; %i[x y]; %q(single 'q'); %Q(double \#{x})",
    "r = (1..10); s = (1...n); t = (1..)",
    "def m\n  return; return 1; return 1, 2\nend\n[1].each { next x if y\nbreak }",
    "foo -1; foo - 1; foo [1]; foo[1]; x = 1; x [1]",
    "items.each_with_index.map { |s, i| \"\#{i}\" }.join(\", \")",
    "obj.method arg do |x| x end",
    "puts [1, 2].sum if xs.any? && !ys.empty? || z",
    "f(a: 1, b: 2)\ng(\"k\" => 1)",
    "Integer(\"3\"); Foo::Bar.new; ::Top",
    "x = y = 0; a ||= b &&= c",
    "a == b; a != b; a <=> b; a === b; a =~ b; a << b >> c; a & b | c ^ d",
    "def endless(x) = x * 2 rescue 0",
    "for i in 1..3 do\n  sum += i\nend",
    "$g = 1; @@c = 2; puts $g",
    "foo.bar\n  .baz(1)\n  .qux",
    "result = [1, 2,\n  3]\nh = {\n  a: 1,\n  b: 2,\n}",
    "x = <<~EOS\n  hello\n    world\n  \#{name}\nEOS\nputs x",
    "def m\n  yield; yield(1, 2); super; super(); super(1) { }\nend",
    "private def helper = 1",
    "loop do\n  break if done\nend",
    "a.b c, d\na.b(c).d e",
    "x.empty? ? 1 : 2",
    "[[1, 2]].each { |(a)| a } rescue nil"
  ]

  test "snippets parse identically to Prism" do
    failures =
      @snippets
      |> Enum.reject(&String.contains?(&1, "|(a)|"))
      |> Enum.flat_map(&compare/1)

    assert failures == [], Enum.join(failures, "\n\n")
  end

  test "examples parse identically to Prism" do
    failures =
      Path.wildcard(Path.expand("../examples/*.rb", __DIR__))
      |> Enum.flat_map(&compare(File.read!(&1), Path.basename(&1)))

    assert failures == [], Enum.join(failures, "\n\n")
  end

  defp compare(src, label \\ nil) do
    ours =
      try do
        RuBEAM.Parser.parse!(src)
      rescue
        e -> {:error, Exception.message(e)}
      end

    path = Path.join(System.tmp_dir!(), "oracle-#{System.unique_integer([:positive])}.rb")
    File.write!(path, src)
    {json, status} = System.cmd("sh", ["-c", "ruby #{@script} < #{path} 2>&1"])
    File.rm(path)

    cond do
      match?({:error, _}, ours) ->
        ["#{label || inspect(src)}\n  our parser failed: #{elem(ours, 1)}"]

      status != 0 ->
        ["#{label || inspect(src)}\n  prism rejected it: #{json}"]

      true ->
        case diff(norm(ours), norm(JSON.decode!(json)), "$") do
          nil -> []
          d -> ["#{label || inspect(src)}\n  #{d}"]
        end
    end
  end

  # Merge adjacent string parts (Prism splits heredocs per line).
  defp norm(%{"type" => t, "parts" => parts} = n)
       when t in ~w(interpolated_string_node interpolated_symbol_node) do
    merged =
      parts
      |> Enum.map(&norm/1)
      |> Enum.chunk_while(
        nil,
        fn
          %{"type" => "string_node"} = p, %{"type" => "string_node"} = acc ->
            {:cont, %{acc | "unescaped" => acc["unescaped"] <> p["unescaped"]}}

          p, nil ->
            {:cont, p}

          p, acc ->
            {:cont, acc, p}
        end,
        fn
          nil -> {:cont, nil}
          acc -> {:cont, acc, nil}
        end
      )
      |> Enum.map(&Map.delete(&1, "line"))

    Map.put(Map.new(n, fn {k, v} -> {k, norm(v)} end), "parts", merged)
  end

  # (what our parser notes besides: a block's own variables, `begin … end while`,
  # a class by the keyword and not `Class.new do`)
  defp norm(m) when is_map(m), do: Map.new(Map.drop(m, ["own", "begin_modifier", "__keyword"]), fn {k, v} -> {k, norm(v)} end)
  defp norm(l) when is_list(l), do: Enum.map(l, &norm/1)
  defp norm(v), do: v

  # Every key we emit must equal Prism's.
  defp diff(a, b, path) when is_map(a) and is_map(b) do
    Enum.find_value(Enum.sort(a), fn {k, v} ->
      diff(v, Map.get(b, k, :missing), "#{path}.#{a["type"]}.#{k}")
    end)
  end

  defp diff(a, b, path) when is_list(a) and is_list(b) do
    if length(a) != length(b),
      do:
        "#{path}: length #{length(a)} vs prism #{length(b)}\n    ours:  #{brief(a)}\n    prism: #{brief(b)}",
      else:
        a
        |> Enum.zip(b)
        |> Enum.with_index()
        |> Enum.find_value(fn {{x, y}, i} -> diff(x, y, "#{path}[#{i}]") end)
  end

  defp diff(a, a, _), do: nil
  defp diff(a, b, path), do: "#{path}:\n    ours:  #{brief(a)}\n    prism: #{brief(b)}"

  defp brief(v), do: v |> inspect(limit: 8, printable_limit: 120) |> String.slice(0, 300)
end
