defmodule RuBEAM.Compiler.Structs do
  @moduledoc """
  `Struct.new(:a, :b)` in a closed program is a class definition, so it's
  expanded before compilation:

      Point = Struct.new(:x, :y) do ... end     class Point; <generated>; ... end
      class P < Struct.new(:x, :y); ...; end    class P; <generated>; ...; end

  The generated members (accessors, `initialize`, `members`, `to_a`/`to_h`,
  `[]`/`[]=`, `==`, `each`, `inspect`) are written as Ruby and parsed; methods
  the class body defines itself win. `keyword_init: true` gives a keyword
  `initialize`.
  """
  alias RuBEAM.Parser

  # `Value = DelegateClass(::Time)` (ActiveSupport::Delegation's too): a
  # class, whose superclass the compiler takes for SimpleDelegator
  def run(%{"type" => "constant_write_node", "value" => %{"type" => "call_node", "name" => "DelegateClass", "arguments" => %{"arguments" => [_]}} = value} = cw) do
    %{"type" => "class_node", "name" => cw["name"], "line" => cw["line"], "superclass" => value,
      "body" => %{"type" => "statements_node", "line" => cw["line"], "body" => []}}
  end

  def run(%{"type" => "constant_write_node", "value" => value} = cw) do
    case struct_call(value) do
      nil ->
        walk(cw)

      {fields, kw?, block_body} ->
        line = cw["line"]
        own = run(body_list(block_body)) |> RuBEAM.Lower.mark_private()
        %{"type" => "class_node", "name" => cw["name"], "line" => line, "superclass" => nil,
          "body" => %{"type" => "statements_node", "line" => line, "body" => members(cw["name"], fields, kw?, own, line)}}
    end
  end

  def run(%{"type" => "class_node", "superclass" => sup} = c) when sup != nil do
    case struct_call(sup) do
      nil ->
        walk(c)

      {fields, kw?, _} ->
        line = c["line"]
        own = run(body_list(c["body"])) |> RuBEAM.Lower.mark_private()
        name = c["name"] || last_name(c["constant_path"])
        %{c | "superclass" => nil, "body" => %{"type" => "statements_node", "line" => line, "body" => members(name, fields, kw?, own, line)}}
    end
  end

  def run(%{"type" => "statements_node", "body" => body} = n) when is_list(body),
    do: %{n | "body" => body |> Enum.flat_map_reduce(%{}, &forwardable/2) |> elem(0)}

  def run(%{"type" => _} = n), do: walk(n)
  def run(list) when is_list(list), do: Enum.map(list, &run/1)
  def run(other), do: other

  # Forwardable, expanded to plain methods:
  #   def_delegators :@io, :read, :write     def read(*a, **k, &b) = @io.read(*a, **k, &b) ...
  #   def_delegator :@io, :read, :get        def get(...) = @io.read(...)
  #   delegate [:size, :each] => :@items
  # literal constants of the body (`METHODS = [:read, :write]`) for `*METHODS`
  defp forwardable(%{"type" => "constant_write_node", "name" => name, "value" => v} = cw, consts) do
    consts = if (lit = literal(unfreeze(v))) != nil, do: Map.put(consts, name, lit), else: consts
    {[run(cw)], consts}
  end

  defp forwardable(%{"type" => "call_node", "receiver" => nil, "name" => n, "arguments" => %{"arguments" => args}, "block" => nil} = c, consts)
       when n in ~w(def_delegators def_instance_delegators def_delegator def_instance_delegator delegate instance_delegate) do
    values =
      Enum.flat_map(args, fn
        %{"type" => "splat_node", "expression" => %{"type" => "constant_read_node", "name" => k}} -> List.wrap(consts[k] || [nil])
        a -> [literal(a)]
      end)

    {expand_delegators(c, n, values), consts}
  end

  # `attr :name` is the old spelling of attr_reader
  defp forwardable(%{"type" => "call_node", "receiver" => nil, "name" => "attr", "arguments" => %{"arguments" => args}} = c, consts) do
    if Enum.all?(args, &(&1["type"] in ["symbol_node", "string_node"])),
      do: {[%{c | "name" => "attr_reader"}], consts},
      else: {[run(c)], consts}
  end

  defp forwardable(st, consts), do: {[run(st)], consts}

  @doc """
  `attr_reader :port, *REQUIRED`, with REQUIRED a list of names the class body
  gives (a literal, or `ALL - %i[type]`): the names in its place. Before
  Desugar and Lower, which expand attr_writer.
  """
  def attr_lists(%{"type" => "statements_node", "body" => body} = n) when is_list(body),
    do: %{n | "body" => body |> Enum.map_reduce(%{}, &attr_list/2) |> elem(0)}

  def attr_lists(n), do: n

  defp attr_list(%{"type" => t, "body" => %{} = b} = n, consts) when t in ["class_node", "module_node", "singleton_class_node"],
    do: {%{n | "body" => attr_lists(b)}, consts}

  defp attr_list(%{"type" => "constant_write_node", "name" => name, "value" => v} = cw, consts) do
    lit = names(unfreeze(v), consts)
    {cw, if(is_list(lit), do: Map.put(consts, name, lit), else: Map.delete(consts, name))}
  end

  defp attr_list(%{"type" => "call_node", "receiver" => nil, "name" => n, "arguments" => %{"arguments" => args} = as} = c, consts)
       when n in ~w(attr_reader attr_accessor attr_writer) do
    args =
      Enum.flat_map(args, fn
        %{"type" => "splat_node", "expression" => %{"type" => "constant_read_node", "name" => k}} = splat ->
          names = consts[k] || []
          if names != [] and Enum.all?(names, &is_binary/1), do: for(s <- names, do: %{"type" => "symbol_node", "unescaped" => s, "line" => c["line"]}), else: [splat]

        a ->
          [a]
      end)

    {%{c | "arguments" => %{as | "arguments" => args}}, consts}
  end

  defp attr_list(st, consts), do: {st, consts}

  # a literal, or `ALL - %i[type level]`, `READ + WRITE` of literals
  defp names(%{"type" => "constant_read_node", "name" => k}, consts), do: consts[k]

  defp names(%{"type" => "call_node", "name" => op, "receiver" => %{} = a, "arguments" => %{"arguments" => [b]}}, consts) when op in ["-", "+"] do
    with [_ | _] = a <- names(a, consts), [_ | _] = b <- names(b, consts), do: if(op == "-", do: Enum.reject(a, &(&1 in b)), else: a ++ b), else: (_ -> nil)
  end

  defp names(v, _), do: literal(v)

  defp unfreeze(%{"type" => "call_node", "name" => "freeze", "receiver" => r}), do: r
  defp unfreeze(v), do: v

  defp expand_delegators(c, n, values) do
    pairs =
      case {n, values} do
        {d, [to | methods]} when d in ~w(def_delegators def_instance_delegators) -> for m <- methods, do: {to, m, m}
        {d, [to, m]} when d in ~w(def_delegator def_instance_delegator) -> [{to, m, m}]
        {d, [to, m, as]} when d in ~w(def_delegator def_instance_delegator) -> [{to, m, as}]
        {d, [%{} = map]} when d in ~w(delegate instance_delegate) -> for {ms, to} <- map, m <- List.wrap(ms), do: {to, m, m}
        _ -> :dynamic
      end

    if pairs == :dynamic or Enum.any?(pairs, fn {to, m, as} -> not (is_binary(to) and is_binary(m) and is_binary(as)) end) do
      [run(c)]
    else
      src =
        Enum.map_join(pairs, "\n", fn {to, m, as} ->
          delegator(to, m, as)
        end)

      %{"statements" => %{"body" => defs}} = Parser.parse_string!(src, "forwardable")
      Enum.map(defs, &relines(&1, c["line"]))
    end
  end

  # (a setter and an operator are written as such: `x.comment=(*args)` isn't Ruby)
  defp delegator(to, m, as) do
    cond do
      m == "[]" -> "def #{as}(*args)\n  #{to}[*args]\nend"
      m == "[]=" -> "def #{as}(key, value)\n  #{to}[key] = value\nend"
      Regex.match?(~r/^\w+=$/u, m) -> "def #{as}(value)\n  #{to}.#{String.trim_trailing(m, "=")} = value\nend"
      m in ["!", "~", "+@", "-@"] -> "def #{as}\n  #{String.first(m)}#{to}\nend"
      Regex.match?(~r/^\W+$/u, m) -> "def #{as}(other)\n  #{to} #{m} other\nend"
      true -> "def #{as}(*args, &block)\n  #{to}.#{m}(*args, &block)\nend"
    end
  end

  defp literal(%{"type" => t, "unescaped" => s}) when t in ["symbol_node", "string_node"], do: s
  defp literal(%{"type" => "array_node", "elements" => es}), do: Enum.map(es, &literal/1)

  defp literal(%{"type" => t, "elements" => es}) when t in ["keyword_hash_node", "hash_node"],
    do: Map.new(es, fn e -> {literal(e["key"]), literal(e["value"])} end)

  defp literal(_), do: nil

  defp walk(n), do: Map.new(n, fn {k, v} -> {k, run(v)} end)

  # Struct.new(:a, :b[, keyword_init: true]) [do ... end] -> {fields, kw?, block body}
  defp struct_call(%{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "constant_read_node", "name" => "Struct"}} = c) do
    args = (c["arguments"] && c["arguments"]["arguments"]) || []
    {syms, opts} = Enum.split_with(args, &(&1["type"] == "symbol_node"))

    if syms != [] and Enum.all?(opts, &(&1["type"] == "keyword_hash_node")) do
      kw? =
        Enum.any?(opts, fn kh ->
          Enum.any?(kh["elements"], &match?(%{"key" => %{"unescaped" => "keyword_init"}, "value" => %{"type" => "true_node"}}, &1))
        end)

      body = c["block"] && c["block"]["body"]
      {Enum.map(syms, & &1["unescaped"]), kw?, body}
    end
  end

  # Data.define(:a, :b) [do ... end]
  defp struct_call(%{"type" => "call_node", "name" => "define", "receiver" => %{"type" => "constant_read_node", "name" => "Data"}} = c) do
    args = (c["arguments"] && c["arguments"]["arguments"]) || []

    if Enum.all?(args, &(&1["type"] == "symbol_node")),
      do: {Enum.map(args, & &1["unescaped"]), :data, c["block"] && c["block"]["body"]}
  end

  defp struct_call(_), do: nil

  defp body_list(nil), do: []
  defp body_list(%{"type" => "statements_node", "body" => b}), do: b
  defp body_list(other), do: [other]

  defp last_name(%{"name" => n}), do: n
  defp last_name(_), do: "Struct"

  @keywords ~w(alias and begin break case class def defined? do else elsif end ensure false for if in module
                next nil not or redo rescue retry return self super then true undef unless until when while yield)

  # a member named like a keyword (`Struct.new(:name, :alias)`) or a
  # predicate (`:exclude_end?`) can't be a local, and the latter no ivar
  defp plain?(f), do: f not in @keywords and not String.ends_with?(f, ["?", "!"])
  defp local(f), do: if(plain?(f), do: f, else: "__member_" <> safe(f))
  defp iv(f), do: "@" <> safe(f)
  defp safe(f), do: f |> String.replace("?", "_p") |> String.replace("!", "_b")

  # the generated methods and the class's own. One that overrides a member and
  # calls super (`def model = super || default`) reaches it under a hidden name
  defp members(name, fields, kw?, own, line) do
    over = for %{"type" => "def_node", "receiver" => nil, "name" => n} = d <- own, RuBEAM.Compiler.Namespaces.calls_super?(d["body"]), into: MapSet.new(), do: n
    gen = generated(name, fields, kw?, Enum.reject(own, &(&1["type"] == "def_node" and &1["name"] in over)), line)
    over = MapSet.intersection(over, MapSet.new(for %{"type" => "def_node", "receiver" => nil, "name" => n} <- gen, do: n))

    Enum.map(gen, fn
      %{"type" => "def_node", "receiver" => nil, "name" => n} = d -> if n in over, do: %{d | "name" => "__struct_" <> n}, else: d
      st -> st
    end) ++
      Enum.map(own, fn
        %{"type" => "def_node", "receiver" => nil, "name" => n} = d -> if n in over, do: RuBEAM.Compiler.Namespaces.super_to_call(d, "__struct_" <> n), else: d
        st -> st
      end)
  end

  # Data: immutable, built from keywords or positions (all required)
  defp generated(_name, fields, :data, own, line) do
    defined = MapSet.new(for %{"type" => "def_node", "receiver" => nil, "name" => n} <- own, do: n)
    syms = Enum.map_join(fields, ", ", &":#{&1}")
    ivars = Enum.map_join(fields, ", ", &iv/1)
    to_h = Enum.map_join(fields, ", ", &":#{&1} => #{iv(&1)}")
    inspect = Enum.map_join(fields, ", ", fn f -> "#{f}=\#{#{iv(f)}.inspect}" end)
    n = length(fields)

    init = """
      def initialize(*__args, **__kw)
        if __args.size > #{n}
          raise ArgumentError, "wrong number of arguments (given \#{__args.size}, expected 0..#{n})"
        end
        __args.each_with_index { |v, i| __kw[[#{syms}][i]] = v }
        __missing = [#{syms}] - __kw.keys
        unless __missing.empty?
          raise ArgumentError, "missing keyword\#{__missing.size > 1 ? "s" : ""}: \#{__missing.map(&:inspect).join(", ")}"
        end
        __unknown = __kw.keys - [#{syms}]
        unless __unknown.empty?
          raise ArgumentError, "unknown keyword\#{__unknown.size > 1 ? "s" : ""}: \#{__unknown.map(&:inspect).join(", ")}"
        end
    #{Enum.map_join(fields, "\n", &"    #{iv(&1)} = __kw[:#{&1}]")}
      end
    """

    methods = [
      {"initialize", init},
      {"__struct_values", "  def __struct_values = [#{ivars}]"},
      {"to_h", "  def to_h(&block) = block ? {#{to_h}}.to_h(&block) : {#{to_h}}"},
      {"members", "  def members = [#{syms}]"},
      {"deconstruct", "  def deconstruct = [#{ivars}]"},
      {"deconstruct_keys", "  def deconstruct_keys(keys) = keys ? to_h.slice(*keys) : to_h"},
      {"with", "  def with(**kw) = kw.empty? ? self : self.class.new(**to_h.merge(kw))"},
      {"==", "  def ==(other) = other.class == self.class && other.__struct_values == __struct_values"},
      {"eql?", "  def eql?(other) = self == other"},
      {"hash", "  def hash = [self.class, __struct_values].hash"},
      {"inspect", "  def inspect = \"#<data \#{self.class.name} #{inspect}>\""},
      {"to_s", "  def to_s = inspect"}
    ]

    readers = for f <- fields, not MapSet.member?(defined, f), do: "  def #{f} = #{iv(f)}"

    src =
      ["class Generated", "  def self.members = [#{syms}]"] ++
        readers ++ for({m, code} <- methods, not MapSet.member?(defined, m), do: code) ++ ["end"]

    %{"statements" => %{"body" => [%{"body" => %{"body" => body}}]}} = Parser.parse_string!(Enum.join(src, "\n"), "data")
    Enum.map(body, &relines(&1, line))
  end

  defp generated(name, fields, kw?, own, line) do
    defined = MapSet.new(for %{"type" => "def_node", "receiver" => nil, "name" => n} <- own, do: n)
    syms = Enum.map_join(fields, ", ", &":#{&1}")
    ivars = Enum.map_join(fields, ", ", &iv/1)
    # such members' positional parameters are renamed, keyword ones read from **
    {params, assigns} =
      cond do
        kw? and not Enum.all?(fields, &plain?/1) ->
          syms = Enum.map_join(fields, ", ", &":#{&1}")

          {"**__kw",
           "    __unknown = __kw.keys - [#{syms}]\n" <>
             "    raise ArgumentError, \"unknown keywords: \#{__unknown.join(\", \")}\" unless __unknown.empty?\n" <>
             Enum.map_join(fields, "\n", &"    #{iv(&1)} = __kw[:#{&1}]")}

        kw? ->
          {Enum.map_join(fields, ", ", &"#{&1}: nil"), Enum.map_join(fields, "\n", &"    #{iv(&1)} = #{&1}")}

        true ->
          {Enum.map_join(fields, ", ", &"#{local(&1)} = nil"), Enum.map_join(fields, "\n", &"    #{iv(&1)} = #{local(&1)}")}
      end

    index = fields |> Enum.with_index() |> Enum.map_join("\n", fn {f, i} -> "    when #{i}, #{i - length(fields)}, :#{f}, \"#{f}\" then #{iv(f)}" end)
    set_index = fields |> Enum.with_index() |> Enum.map_join("\n", fn {f, i} -> "    when #{i}, #{i - length(fields)}, :#{f}, \"#{f}\" then #{iv(f)} = value" end)
    inspect = Enum.map_join(fields, ", ", fn f -> "#{if plain?(f) or f in @keywords, do: f, else: ":" <> f}=\#{#{iv(f)}.inspect}" end)
    to_h = Enum.map_join(fields, ", ", &":#{&1} => #{iv(&1)}")
    short = name |> String.split("::") |> List.last()

    methods = [
      {"initialize", "  def initialize(#{params})\n#{assigns}\n  end"},
      # (the generated methods use __struct_values, never a user-overridable to_a)
      {"__struct_values", "  def __struct_values = [#{ivars}]"},
      {"to_a", "  def to_a = [#{ivars}]"},
      {"deconstruct", "  def deconstruct = to_a"},
      {"values", "  def values = to_a"},
      {"to_h", "  def to_h(&block) = block ? {#{to_h}}.to_h(&block) : {#{to_h}}"},
      {"members", "  def members = [#{syms}]"},
      {"size", "  def size = #{length(fields)}"},
      {"length", "  def length = #{length(fields)}"},
      {"each", "  def each(&block) = __struct_values.each(&block)"},
      {"__no_member",
       "  def __no_member(key)\n" <>
         "    raise NameError, \"no member '\#{key}' in struct\" unless key.is_a?(Integer)\n" <>
         "    raise IndexError, \"offset \#{key} too \#{key < 0 ? 'small' : 'large'} for struct(size:#{length(fields)})\"\n  end"},
      {"[]", "  def [](key)\n    case key\n#{index}\n    else __no_member(key)\n    end\n  end"},
      {"[]=", "  def []=(key, value)\n    case key\n#{set_index}\n    else __no_member(key)\n    end\n  end"},
      {"==", "  def ==(other) = other.class == self.class && other.__struct_values == __struct_values"},
      {"eql?", "  def eql?(other) = self == other"},
      {"hash", "  def hash = __struct_values.hash"},
      {"inspect", "  def inspect = \"#<struct #{short} #{inspect}>\""},
      {"to_s", "  def to_s = inspect"}
    ]

    # (`exclude_end?=` can't be written as a def: such members are set through []=)
    accessors =
      for(f <- fields, f not in defined, do: "  def #{f} = #{iv(f)}") ++
        for f <- fields, (f <> "=") not in defined, not String.ends_with?(f, ["?", "!"]), do: "  def #{f}=(value)\n    #{iv(f)} = value\n  end"

    src =
      ["class Generated", "  def self.members = [#{syms}]"] ++
        accessors ++ for({n, code} <- methods, not MapSet.member?(defined, n), do: code) ++ ["end"]

    %{"statements" => %{"body" => [%{"body" => %{"body" => body}}]}} = Parser.parse_string!(Enum.join(src, "\n"), "struct")
    Enum.map(body, &relines(&1, line))
  end

  defp relines(%{"type" => _} = n, line), do: n |> Map.new(fn {k, v} -> {k, relines(v, line)} end) |> Map.put("line", line)
  defp relines(list, line) when is_list(list), do: Enum.map(list, &relines(&1, line))
  defp relines(other, _line), do: other
end
