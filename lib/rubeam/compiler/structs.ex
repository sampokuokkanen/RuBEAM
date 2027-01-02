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

  # `Options = Base.new(:a, :b) do … end` and `class Options < Base.new(:a, :b)`, with
  # `class Base < Struct`: a class under Base with the members. Struct's own methods, which
  # Base's reach with `super`, are a module that Base includes (struct_methods/0).
  def run(%{"type" => "constant_write_node", "value" => %{"type" => "call_node", "name" => "new"} = v} = cw) when not is_map_key(cw, "__struct") do
    case under_struct(v, Process.get({__MODULE__, :bases}, MapSet.new())) do
      nil -> run(Map.put(cw, "__struct", true))
      {base, fields, kw?, block_body} -> sub_struct(%{"type" => "class_node", "name" => cw["name"], "line" => cw["line"]}, cw["name"], base, fields, kw?, block_body)
    end
  end

  def run(%{"type" => "class_node", "superclass" => %{"type" => "call_node", "name" => "new", "receiver" => %{"name" => r}} = sup} = c) when r not in ["Struct", "Class"] do
    case under_struct(sup, :any) do
      nil -> walk(c)
      {base, fields, kw?, _} -> sub_struct(c, c["name"] || last_name(c["constant_path"]), base, fields, kw?, c["body"])
    end
  end

  def run(%{"type" => "class_node", "superclass" => %{"type" => "constant_read_node", "name" => "Struct"}, "body" => body} = c) do
    l = c["line"]

    includes =
      for m <- [%{"type" => "constant_read_node", "name" => "Enumerable", "line" => l}, %{"type" => "constant_path_node", "parent" => nil, "name" => "RubeamStructMethods", "line" => l}],
          do: %{"type" => "call_node", "receiver" => nil, "name" => "include", "block" => nil, "line" => l, "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [m]}}

    %{c | "body" => %{"type" => "statements_node", "line" => l, "body" => includes ++ [%{"type" => "nil_node", "line" => l} | body |> run() |> body_list()]}}
  end

  # `Guide::Credit = Data.define(:name) do … end`
  def run(%{"type" => "constant_path_write_node", "target" => target, "value" => value} = cw) do
    case struct_call(value) do
      nil ->
        walk(cw)

      _ ->
        c = run(%{"type" => "constant_write_node", "name" => target["name"], "value" => value, "line" => cw["line"]})
        Map.put(c, "constant_path", target)
    end
  end

  def run(%{"type" => "constant_write_node", "value" => value} = cw) do
    cw = Map.delete(cw, "__struct")

    case struct_call(value) do
      nil ->
        walk(cw)

      {fields, kw?, block_body} ->
        line = cw["line"]
        own = block_body |> body_list() |> run() |> alias_generated(fields, kw?, line) |> RuBEAM.Lower.mark_private()
        %{"type" => "class_node", "name" => cw["name"], "line" => line, "superclass" => under(value),
          "body" => %{"type" => "statements_node", "line" => line, "body" => members(cw["name"], fields, kw?, own, line, :block)}}
    end
  end

  def run(%{"type" => "class_node", "superclass" => sup} = c) when sup != nil do
    case struct_call(sup) || named_struct(sup) do
      nil ->
        walk(c)

      {fields, kw?, _} ->
        line = c["line"]
        own = c["body"] |> body_list() |> run() |> alias_generated(fields, kw?, line) |> RuBEAM.Lower.mark_private()
        name = c["name"] || last_name(c["constant_path"])
        %{c | "superclass" => under(sup), "body" => %{"type" => "statements_node", "line" => line, "body" => members(name, fields, kw?, own, line)}}
    end
  end

  def run(%{"type" => "statements_node", "body" => body} = n) when is_list(body),
    do: %{n | "body" => body |> Enum.flat_map_reduce(%{}, &forwardable/2) |> elem(0)}

  def run(%{"type" => _} = n), do: walk(n)
  def run(list) when is_list(list), do: Enum.map(list, &run/1)
  def run(other), do: other

  # its superclass is Struct (or Data), as in Ruby: `value.is_a?(Struct)`
  defp under(%{"receiver" => %{"name" => name}, "line" => l}) when name in ["Struct", "Data"], do: %{"type" => "constant_path_node", "parent" => nil, "name" => name, "line" => l}
  defp under(_), do: nil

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
  def attr_lists(n), do: attr_lists(n, "")

  # (lex: the module around it, for a list that another module gives: `Backoff::ATTRIBUTES + %i[on]`)
  defp attr_lists(%{"type" => "statements_node", "body" => body} = n, lex) when is_list(body),
    do: %{n | "body" => body |> Enum.map_reduce(%{:lex => lex}, &attr_list/2) |> elem(0)}

  defp attr_lists(n, _), do: n

  defp attr_list(%{"type" => t, "body" => %{} = b} = n, consts) when t in ["class_node", "module_node", "singleton_class_node"],
    do: {%{n | "body" => attr_lists(b, under(consts.lex, n))}, consts}

  # `Token = Struct.new(*TOKEN_KEYS) do … end`: the members, written out
  defp attr_list(%{"type" => "constant_write_node", "value" => %{"type" => "call_node", "name" => n, "receiver" => %{"name" => r}, "arguments" => %{"arguments" => as} = args} = v} = cw, consts)
       when {r, n} in [{"Struct", "new"}, {"Data", "define"}] do
    {%{cw | "value" => %{v | "arguments" => %{args | "arguments" => Enum.flat_map(as, &spelled(&1, consts))}}}, consts}
  end

  defp attr_list(%{"type" => "constant_write_node", "name" => name, "value" => v} = cw, consts) do
    lit = names(unfreeze(v), consts)
    if is_list(lit), do: Process.put({:rubeam_name_list, consts.lex <> name}, lit), else: Process.delete({:rubeam_name_list, consts.lex <> name})
    {cw, if(is_list(lit) or is_map(lit), do: Map.put(consts, name, lit), else: Map.delete(consts, name))}
  end

  defp attr_list(%{"type" => "call_node", "receiver" => nil, "name" => n, "arguments" => %{"arguments" => args} = as} = c, consts)
       when n in ~w(attr_reader attr_accessor attr_writer) do
    args =
      Enum.flat_map(args, fn
        %{"type" => "splat_node", "expression" => %{"type" => t} = v} = splat when t in ["constant_read_node", "call_node"] ->
          names = names(v, consts) || []
          if is_list(names) and names != [] and Enum.all?(names, &is_binary/1), do: for(s <- names, do: %{"type" => "symbol_node", "unescaped" => s, "line" => c["line"]}), else: [splat]

        a ->
          [a]
      end)

    {%{c | "arguments" => %{as | "arguments" => args}}, consts}
  end

  defp attr_list(st, consts), do: {st, consts}

  defp under(lex, %{"type" => "singleton_class_node"}), do: lex
  defp under(lex, n), do: lex <> (RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?") <> "::"

  # a literal, or `ALL - %i[type level]`, `READ + WRITE` of literals
  defp names(%{"type" => "parentheses_node", "body" => %{"body" => [v]}}, consts), do: names(v, consts)

  # `FILES.keys`, of a literal Hash
  defp names(%{"type" => "call_node", "name" => "keys", "arguments" => nil, "receiver" => %{} = r}, consts),
    do: if(is_map(map = names(r, consts)), do: Map.keys(map))

  defp names(%{"type" => "constant_path_node"} = v, %{lex: lex}) do
    path = RuBEAM.Compiler.Namespaces.path_name(v)
    segs = String.split(lex, "::", trim: true)
    path && Enum.find_value(length(segs)..0//-1, &Process.get({:rubeam_name_list, segs |> Enum.take(&1) |> Kernel.++([path]) |> Enum.join("::")}))
  end

  defp names(%{"type" => "constant_read_node", "name" => k}, consts), do: consts[k]

  defp names(%{"type" => "call_node", "name" => op, "receiver" => %{} = a, "arguments" => %{"arguments" => [b]}}, consts) when op in ["-", "+"] do
    with [_ | _] = a <- names(a, consts), [_ | _] = b <- names(b, consts), do: if(op == "-", do: Enum.reject(a, &(&1 in b)), else: a ++ b), else: (_ -> nil)
  end

  defp names(v, _), do: literal(v)

  defp spelled(%{"type" => "splat_node", "expression" => %{"type" => "constant_read_node"} = v, "line" => l} = splat, consts) do
    case names(v, consts) do
      [_ | _] = all -> Enum.map(all, &%{"type" => "symbol_node", "unescaped" => &1, "line" => l})
      _ -> [splat]
    end
  end

  defp spelled(a, _), do: [a]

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

  @doc "notes the program's `class X < Struct`, whose `X.new(:a, :b)` makes a class; adds what they include"
  def with_bases(stmts) do
    bases = bases(stmts, MapSet.new())
    Process.put({__MODULE__, :bases}, bases)
    if MapSet.size(bases) == 0, do: stmts, else: struct_methods() ++ stmts
  end

  defp bases(l, acc) when is_list(l), do: Enum.reduce(l, acc, &bases/2)

  defp bases(%{"type" => t, "body" => b} = n, acc) when t in ["class_node", "module_node"] do
    acc = if match?(%{"type" => "constant_read_node", "name" => "Struct"}, n["superclass"]), do: MapSet.put(acc, last_name(n["constant_path"])), else: acc
    bases(body_list(b), acc)
  end

  defp bases(_, acc), do: acc

  defp under_struct(%{"receiver" => %{"type" => t, "name" => r} = base, "arguments" => %{"arguments" => [%{"type" => "symbol_node"} | _]}} = v, bases)
       when t in ["constant_read_node", "constant_path_node"] and r != "Struct" do
    with true <- bases == :any or MapSet.member?(bases, r),
         {fields, kw?, body} <- struct_call(%{v | "receiver" => %{"type" => "constant_read_node", "name" => "Struct"}}),
         do: {base, fields, kw?, body},
         else: (_ -> nil)
  end

  defp under_struct(_, _), do: nil

  defp sub_struct(c, name, base, fields, kw?, body) do
    line = c["line"]
    own = body |> body_list() |> run() |> alias_generated(fields, kw?, line) |> RuBEAM.Lower.mark_private()
    names = MapSet.new(["initialize", "members", "__struct_values"] ++ fields ++ Enum.map(fields, &(&1 <> "=")) ++ [below("initialize")] ++ Enum.flat_map(fields, &[below(&1), below(&1 <> "=")]))
    mine = Enum.reject(members(name, fields, kw?, own, line), &(&1["type"] == "def_node" and &1["receiver"] == nil and not MapSet.member?(names, &1["name"])))
    # (what the class writes itself is there whatever its name)
    kept = Enum.filter(own, &(&1["type"] == "def_node" and &1["receiver"] == nil and not MapSet.member?(names, &1["name"])))
    Map.merge(c, %{"superclass" => base, "body" => %{"type" => "statements_node", "line" => line, "body" => mine ++ kept}})
  end

  # what Struct has for a struct of any members
  defp struct_methods do
    src = """
    module RubeamStructMethods
      def to_a = __struct_values
      def deconstruct = __struct_values
      def values = __struct_values
      def size = members.size
      def length = members.size
      def to_h(&block) = block ? members.zip(__struct_values).to_h(&block) : members.zip(__struct_values).to_h
      def values_at(*at) = __struct_values.values_at(*at)
      def each(&block)
        return to_enum(:each) unless block
        __struct_values.each(&block)
        self
      end
      def each_pair(&block)
        return to_enum(:each_pair) unless block
        members.zip(__struct_values).each(&block)
        self
      end
      def deconstruct_keys(keys)
        return members.zip(__struct_values).to_h unless keys
        names = members
        keys.size > names.size ? {} : members.zip(__struct_values).to_h.slice(*keys.take_while { |k| names.include?(k) })
      end
      def __struct_member(key)
        if key.is_a?(Integer)
          name = members[key]
          raise IndexError, "offset \#{key} too \#{key < 0 ? "small" : "large"} for struct(size:\#{members.size})" unless name
          name
        else
          raise NameError, "no member '\#{key}' in struct" unless members.include?(key.to_sym)
          key
        end
      end
      def [](key) = instance_variable_get("@\#{__struct_member(key)}")
      def []=(key, value)
        instance_variable_set("@\#{__struct_member(key)}", value)
      end
      def dig(key, *rest)
        found = self[key]
        rest.empty? || found.nil? ? found : found.dig(*rest)
      end
      def ==(other) = other.class == self.class && other.__struct_values == __struct_values
      def eql?(other) = self == other
      def hash = __struct_values.hash
      def inspect = "#<struct \#{self.class.name} \#{members.zip(__struct_values).map { |k, v| "\#{k}=\#{v.inspect}" }.join(", ")}>"
      def to_s = inspect
    end
    """

    Parser.parse_string!(src, "struct")["statements"]["body"]
  end

  # Struct.new(:a, :b[, keyword_init: true]) [do ... end] -> {fields, kw?, block body}
  # `::Struct.new(:a)`, where a module around has a Struct of its own
  defp struct_call(%{"type" => "call_node", "receiver" => %{"type" => "constant_path_node", "parent" => nil, "name" => s} = r} = c) when s in ["Struct", "Data"],
    do: struct_call(%{c | "receiver" => %{"type" => "constant_read_node", "name" => s, "line" => r["line"]}})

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

  # `class Empty < Struct.new("Name")`, with members or none: Struct::Name is only the
  # superclass's name, and the class has its own
  defp named_struct(%{"type" => "call_node", "name" => "new", "receiver" => %{"name" => "Struct"} = r, "arguments" => %{"arguments" => [%{"type" => "string_node"} | rest]} = args} = c) do
    if rest == [],
      do: {[], false, nil},
      else: struct_call(%{c | "receiver" => %{r | "type" => "constant_read_node"}, "arguments" => %{args | "arguments" => rest}})
  end

  defp named_struct(_), do: nil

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

  # `alias_method :member_set, :[]=` above a `def []=` of the class's own: the generated
  # method, under the new name
  defp alias_generated(own, fields, kw?, line) do
    own
    |> Enum.with_index()
    |> Enum.map(fn {st, i} ->
      with {to, from} <- alias_names(st),
           {before, later} = Enum.split(own, i),
           true <- defines?(later, from) and not defines?(before, from),
           %{} = d <- Enum.find(generated(nil, fields, kw?, [], line), &(&1["type"] == "def_node" and &1["receiver"] == nil and &1["name"] == from)) do
        %{d | "name" => to}
      else
        _ -> st
      end
    end)
  end

  defp defines?(stmts, n), do: Enum.any?(stmts, &(&1["type"] == "def_node" and &1["receiver"] == nil and &1["name"] == n))

  defp alias_names(%{"type" => "call_node", "name" => "alias_method", "receiver" => nil, "arguments" => %{"arguments" => [%{"unescaped" => to}, %{"unescaped" => from}]}}), do: {to, from}
  defp alias_names(%{"type" => "alias_node", "new_name" => to, "old_name" => from}) when is_binary(from), do: {to, from}
  defp alias_names(_), do: nil

  # the generated methods and the class's own. One that overrides a member and
  # calls super (`def model = super || default`) reaches it under a hidden name
  # (:block: what's written in the block is in the class that has the members, so its `super` is Struct's own method)
  defp members(name, fields, kw?, own, line, form \\ :class) do
    if Enum.any?(own, &match?(%{"type" => "call_node", "name" => "include", "receiver" => nil}, &1)),
      do: members_below(name, fields, kw?, own, line),
      else: members_of(name, fields, kw?, own, line, form)
  end

  # `class Req < Struct.new(:a); include Defaults`: a method of the module comes before the
  # struct's (its `initialize`, in aws-sdk's types), so those are in a module included first
  defp members_below(name, fields, kw?, own, line) do
    {single, gen} = generated(name, fields, kw?, [], line) |> Enum.split_with(&(&1["type"] == "def_node" and &1["receiver"] != nil))
    m = %{"type" => "constant_read_node", "name" => "RubeamStructMembers", "line" => line}

    single ++
      [
        %{"type" => "module_node", "name" => m["name"], "constant_path" => m, "line" => line, "body" => %{"type" => "statements_node", "line" => line, "body" => gen}},
        %{"type" => "call_node", "receiver" => nil, "name" => "include", "block" => nil, "line" => line, "arguments" => %{"type" => "arguments_node", "line" => line, "arguments" => [m]}}
      ] ++ own
  end

  defp members_of(name, fields, kw?, own, line, form) do
    over = for %{"type" => "def_node", "receiver" => nil, "name" => n} = d <- own, RuBEAM.Compiler.Namespaces.calls_super?(d["body"]), into: MapSet.new(), do: n
    won = if form == :block, do: Enum.reject(fields, &(&1 in over)), else: fields
    gen = generated(name, fields, kw?, Enum.reject(own, &(&1["type"] == "def_node" and &1["name"] in over)), line, won)
    over = MapSet.intersection(over, MapSet.new(for %{"type" => "def_node", "receiver" => nil, "name" => n} <- gen, do: n))

    Enum.map(gen, fn
      %{"type" => "def_node", "receiver" => nil, "name" => n} = d -> if n in over, do: %{d | "name" => below(n)}, else: d
      st -> st
    end) ++
      Enum.map(own, fn
        %{"type" => "def_node", "receiver" => nil, "name" => n} = d -> if n in over, do: RuBEAM.Compiler.Namespaces.super_to_call(d, below(n)), else: d
        st -> st
      end)
  end

  # the generated method that one of the class's own calls with `super` (not `__struct_`, as __struct_values is another)
  defp below(n), do: "__struct_below_" <> n

  # Data: immutable, built from keywords or positions (all required)
  # (won: the members that have their name instead of a method of Struct's: `Struct.new(:values, :size)`. Not `members`,
  # which the others here ask)
  defp generated(name, fields, kw?, own, line), do: generated(name, fields, kw?, own, line, fields)

  defp generated(_name, fields, :data, own, line, won) do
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
      {"deconstruct_keys", "  def deconstruct_keys(keys)\n    return {#{to_h}} unless keys\n    names = members\n    keys.size > names.size ? {} : {#{to_h}}.slice(*keys.take_while { |k| names.include?(k) })\n  end"},
      {"with", "  def with(**kw) = kw.empty? ? self : self.class.new(**{#{to_h}}.merge(kw))"},
      {"==", "  def ==(other) = other.class == self.class && other.__struct_values == __struct_values"},
      {"eql?", "  def eql?(other) = self == other"},
      {"hash", "  def hash = [self.class, __struct_values].hash"},
      {"inspect", "  def inspect = \"#<data \#{self.class.name} #{inspect}>\""},
      {"to_s", (if "inspect" in won, do: "  def to_s = \"#<data \#{self.class.name} #{inspect}>\"", else: "  def to_s = inspect")}
    ]

    readers = for f <- fields, not MapSet.member?(defined, f), do: "  def #{f} = #{iv(f)}"

    src =
      ["class Generated", "  def self.members = [#{syms}]"] ++
        readers ++ for({m, code} <- methods, not MapSet.member?(defined, m) and (m in ["members", "__struct_values"] or m not in won), do: code) ++ ["end"]

    %{"statements" => %{"body" => [%{"body" => %{"body" => body}}]}} = Parser.parse_string!(Enum.join(src, "\n"), "data")
    Enum.map(body, &relines(&1, line))
  end

  defp generated(_name, fields, kw?, own, line, won) do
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

    methods = [
      {"initialize", "  def initialize(#{params})\n#{assigns}\n  end"},
      # (the generated methods use __struct_values, never a user-overridable to_a)
      {"__struct_values", "  def __struct_values = [#{ivars}]"},
      {"to_a", "  def to_a = [#{ivars}]"},
      {"deconstruct", "  def deconstruct = [#{ivars}]"},
      {"deconstruct_keys", "  def deconstruct_keys(keys)\n    return {#{to_h}} unless keys\n    names = members\n    keys.size > names.size ? {} : {#{to_h}}.slice(*keys.take_while { |k| names.include?(k) })\n  end"},
      {"values", "  def values = [#{ivars}]"},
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
      {"inspect", "  def inspect = \"#<struct \#{(n = self.class.name) ? n + \" \" : \"\"}#{inspect}>\""},
      {"to_s", (if "inspect" in won, do: "  def to_s = \"#<struct \#{(n = self.class.name) ? n + \" \" : \"\"}#{inspect}>\"", else: "  def to_s = inspect")}
    ]

    # (`exclude_end?=` can't be written as a def: such members are set through []=)
    accessors =
      for(f <- fields, f not in defined, do: "  def #{f} = #{iv(f)}") ++
        for f <- fields, (f <> "=") not in defined, not String.ends_with?(f, ["?", "!"]), do: "  def #{f}=(value)\n    #{iv(f)} = value\n  end"

    src =
      ["class Generated", "  def self.members = [#{syms}]"] ++
        accessors ++ for({n, code} <- methods, not MapSet.member?(defined, n) and (n in ["members", "__struct_values"] or n not in won), do: code) ++ ["end"]

    %{"statements" => %{"body" => [%{"body" => %{"body" => body}}]}} = Parser.parse_string!(Enum.join(src, "\n"), "struct")
    Enum.map(body, &relines(&1, line))
  end

  defp relines(%{"type" => _} = n, line), do: n |> Map.new(fn {k, v} -> {k, relines(v, line)} end) |> Map.put("line", line)
  defp relines(list, line) when is_list(list), do: Enum.map(list, &relines(&1, line))
  defp relines(other, _line), do: other
end
