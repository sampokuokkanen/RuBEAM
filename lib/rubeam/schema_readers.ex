defmodule RuBEAM.SchemaReaders do
  @moduledoc """
  Attribute readers compiled from the schema cache (`db/schema_cache.yml`,
  which `bin/rails db:schema:cache:dump` writes).

  Rails defines a model's readers at boot, from the columns the database
  reports: `title` is an alias of `_read_attribute_1`, compiled from text, in a
  module included at run time. Calling one from compiled code went through
  the VM's undefined-function handler and the run-time method lookup (about
  0.4 µs a read, CRuby 0.13). With a schema cache the columns are known while
  compiling, so each model gets a compiled reader per column:

      def title
        v = __native__(:Record, :column, self, @attributes, "title")
        :__rubeam_fallback__ == v ? _read_attribute!("title") : v
      end

  It reads the value natively (`RuBEAM.Native.Record.column`) once the
  boot has checked that Rails made the same reader (shims/patches/active_record/
  attribute_methods.rb registers the class's columns); anything else (a value
  not read plainly, a class not registered) is read as Rails' generated reader
  does (`_read_attribute!`). A column the model's own method reads with
  `super` (`def title = super.titleize`) gets its reader in a module the model
  includes (`Post::RuBEAMColumnReaders`), which `super` reaches.

  A reader is compiled only for a model whose table follows from its source:
  `self.table_name = "…"`, or Rails' rule (the class's name without its
  namespace, underscored and pluralized by the default English inflections),
  and only for a column no compiled class in its ancestry defines. The boot
  raises when a compiled reader's column isn't one of the model's attributes
  (a stale cache, or a table name the rule got wrong).

  The cache is `RUBEAM_SCHEMA_CACHE`, else `db/schema_cache.yml` beside the
  program's entry file (a Rails app's root), else `db/schema.rb` there, which
  every Rails app has: the names of the columns are all that's read.
  `RUBEAM_SCHEMA_CACHE=none` compiles without either.
  """

  @doc "the schema cache or schema.rb for a program whose entry is `file`, or nil"
  def path(file) do
    case System.get_env("RUBEAM_SCHEMA_CACHE") do
      # (a migration's models, before the database has what schema.rb says)
      "none" ->
        nil

      p when is_binary(p) and p != "" ->
        if File.regular?(p), do: Path.expand(p), else: raise("RUBEAM_SCHEMA_CACHE=#{p}: no such file")

      _ when is_binary(file) ->
        db = Path.join(Path.dirname(Path.expand(file)), "db")
        Enum.find([Path.join(db, "schema_cache.yml"), Path.join(db, "schema.rb")], &File.regular?/1)

      _ ->
        nil
    end
  end

  @doc "table -> its columns' names, in order, from a schema cache dump (YAML) or a schema.rb"
  def tables(path), do: if(Path.extname(path) == ".rb", do: schema_rb(path), else: cache(path))

  # `create_table "posts" do |t| t.string "title" …`, as Rails' dumper writes it.
  # Anything else is passed over: a column not seen only has no compiled reader.
  defp schema_rb(path) do
    path |> RuBEAM.Cache.read_source!() |> RuBEAM.Parser.parse_string!(path) |> created(%{})
  end

  @not_columns ~w(index foreign_key check_constraint exclusion_constraint unique_constraint primary_key)

  defp created(%{"type" => "call_node", "name" => "create_table", "arguments" => %{"arguments" => [%{"unescaped" => table} | _]}, "block" => %{"type" => "block_node", "parameters" => %{"parameters" => %{"requireds" => [%{"name" => t}]}}, "body" => %{"body" => body}}}, acc) do
    cols =
      for %{"type" => "call_node", "name" => type, "receiver" => %{"name" => ^t}, "arguments" => %{"arguments" => [%{"type" => at, "unescaped" => name} | _]}} <- body,
          at in ["string_node", "symbol_node"],
          type not in @not_columns and type not in ["references", "belongs_to"],
          do: name

    Map.put(acc, table, cols)
  end

  defp created(%{} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> created(v, acc) end)
  defp created(l, acc) when is_list(l), do: Enum.reduce(l, acc, &created/2)
  defp created(_, acc), do: acc

  defp cache(path) do
    path
    |> RuBEAM.Cache.read_source!()
    |> String.split("\n")
    |> Enum.reduce(%{section: nil, table: nil, anchor: nil, anchors: %{}, out: %{}}, &line/2)
    |> Map.fetch!(:out)
  end

  defp line(l, st) do
    cond do
      # a top-level key: columns, primary_keys, indexes, …
      Regex.match?(~r/^[a-z_]+:/, l) -> %{st | section: hd(String.split(l, ":")), table: nil}
      st.section != "columns" -> st
      true -> column_line(l, st)
    end
  end

  defp column_line(l, st) do
    cond do
      m = Regex.run(~r/^  ([^\s:'"\-][^:]*|'[^']*'|"[^"]*"):\s*$/, l) ->
        t = unquote_yaml(Enum.at(m, 1))
        %{st | table: t, out: Map.put(st.out, t, [])}

      st.table == nil ->
        st

      # (a column the dump has written before, as an alias of it: `- *5`)
      m = Regex.run(~r/^  - \*(\S+)\s*$/, l) ->
        add(%{st | anchor: nil}, st.anchors[Enum.at(m, 1)])

      String.starts_with?(l, "  - ") ->
        %{st | anchor: with([_, a] <- Regex.run(~r/^  - &(\S+)/, l), do: a, else: (_ -> nil))}

      m = Regex.run(~r/^    name: (.+)$/, l) ->
        n = unquote_yaml(String.trim(Enum.at(m, 1)))
        st = if st.anchor, do: %{st | anchors: Map.put(st.anchors, st.anchor, n)}, else: st
        add(st, n)

      true ->
        st
    end
  end

  defp add(st, nil), do: st
  defp add(st, n), do: %{st | out: Map.update!(st.out, st.table, &(&1 ++ [n]))}

  defp unquote_yaml("'" <> rest), do: rest |> String.trim_trailing("'") |> String.replace("''", "'")
  defp unquote_yaml("\"" <> rest), do: String.trim_trailing(rest, "\"")
  defp unquote_yaml(s), do: s

  @doc """
  Ruby source reopening each model with its compiled readers (and
  `__rubeam_columns`, the names, for the boot to check), or nil.
  `defined?` answers whether a compiled class in the model's ancestry has a
  method of that name.
  """
  def source(classes, stmts, tables, defined?) do
    # (a class body's statements are `__module_stmt`s of their own once the
    # program is flattened, named by the class's name first in `__lex`)
    bodies =
      for %{"type" => "__module_stmt", "__lex" => [n | _], "stmt" => st} <- stmts, reduce: %{} do
        acc -> Map.update(acc, n, decl(st, %{}), &decl(st, &1))
      end

    models =
      for {name, k} <- classes, not k.module?, model?(name, classes), table = table_name(name, classes, bodies), table != nil,
          cols = Map.get(tables, table), cols != nil, ignored = ignored(name, classes, bodies), ignored != :unknown do
        # (a match in `for` is a filter too: `defined?` may answer false)
        cols = for c <- cols, Regex.match?(~r/\A[a-z_][a-z0-9_]*\z/, c), {c, d} = {c, defined?.(name, c)}, d != true, c not in ignored, do: {c, d}
        {name, cols}
      end

    src =
      for {name, cols} <- Enum.sort(models), cols != [] do
        {own, plain} = Enum.split_with(cols, &(elem(&1, 1) == :own))
        names = Enum.map(cols, &elem(&1, 0))
        at = names |> Enum.with_index() |> Map.new()
        # (a column the model's own method reads with `super`: Rails' reader is
        # behind the class, so this one is, in a module of its own)
        mod =
          if own != [],
            do: "module #{name}::RuBEAMColumnReaders\n" <> readers(own, at) <> "end\n",
            else: ""

        inc = if own != [], do: "  include #{name}::RuBEAMColumnReaders\n", else: ""
        mod <> "class #{name}\n" <> inc <> "  def self.__rubeam_columns = #{inspect(names)}\n" <> readers(plain, at) <> "end\n"
      end

    if src != [], do: Enum.join(src)
  end

  # (read natively once the boot has registered the model's columns; else what
  # Rails' generated reader does, by name)
  defp readers(cols, at) do
    for {n, _} <- cols, into: "" do
      """
        def #{n}
          v = __native__(:Record, :column, self, #{at[n]})
          :__rubeam_fallback__ == v ? _read_attribute!(#{inspect(n)}) : v
        end
      """
    end
  end

  # the columns a model ignores, its own or its superclass's (Rails defines no
  # reader for them, and leaves them out of its attributes): :unknown when the
  # source computes them
  # (Base's own is Rails' default: none)
  defp ignored(n, _, _) when n in [nil, "ActiveRecord::Base"], do: []
  defp ignored(name, classes, bodies), do: bodies[name][:ignored] || ignored(classes[name] && classes[name].sup, classes, bodies)

  # a subclass of ActiveRecord::Base, not Base itself
  defp model?("ActiveRecord::Base", _), do: false

  defp model?(name, classes) do
    case classes[name] do
      %{sup: "ActiveRecord::Base"} -> true
      %{sup: s} when is_binary(s) -> model?(s, classes)
      _ -> false
    end
  end

  # Rails' reset_table_name and compute_table_name, for what the source shows:
  # nil when the table isn't known (an abstract class, an STI subclass, which
  # inherits its superclass's readers, a nested model, a prefix or suffix)
  defp table_name(name, classes, bodies) do
    d = Map.get(bodies, name, %{})
    sup = classes[name].sup

    cond do
      d[:abstract] -> nil
      d[:table] -> d[:table]
      d[:other] -> nil
      sup != "ActiveRecord::Base" and not abstract?(sup, bodies) -> nil
      String.contains?(name, "::") and model?(namespace(name), classes) -> nil
      true -> name |> String.split("::") |> List.last() |> underscore() |> pluralize()
    end
  end

  defp abstract?(name, bodies), do: Map.get(bodies, name, %{})[:abstract] == true
  defp namespace(name), do: name |> String.split("::") |> Enum.drop(-1) |> Enum.join("::")

  # what a class body's statement says about its table
  defp decl(%{"type" => "call_node", "receiver" => %{"type" => "self_node"}, "name" => n} = c, acc) do
    case {n, c["arguments"]} do
      {"table_name=", %{"arguments" => [%{"type" => "string_node", "unescaped" => t}]}} -> Map.put(acc, :table, t)
      {"abstract_class=", %{"arguments" => [%{"type" => "true_node"}]}} -> Map.put(acc, :abstract, true)
      {"ignored_columns=", %{"arguments" => [%{"type" => "array_node", "elements" => els}]}} -> Map.put(acc, :ignored, names(els))
      {n, _} when n in ["ignored_columns=", "only_columns="] -> Map.put(acc, :ignored, :unknown)
      # (a table name computed, a prefix, a suffix, no pluralizing)
      {n, _} when n in ["table_name=", "table_name_prefix=", "table_name_suffix=", "pluralize_table_names=", "abstract_class="] -> Map.put(acc, :other, true)
      _ -> acc
    end
  end

  # (`self.ignored_columns += [...]`)
  defp decl(%{"receiver" => %{"type" => "self_node"}, "read_name" => n}, acc) when n in ["ignored_columns", "only_columns"], do: Map.put(acc, :ignored, :unknown)
  defp decl(_, acc), do: acc

  defp names(els) do
    ns = for %{"type" => t, "unescaped" => n} when t in ["string_node", "symbol_node"] <- els, do: n
    if length(ns) == length(els), do: ns, else: :unknown
  end

  @doc "ActiveSupport's underscore, for a constant's last segment"
  def underscore(s) do
    s
    |> String.replace(~r/([A-Z\d]+)([A-Z][a-z])/, "\\1_\\2")
    |> String.replace(~r/([a-z\d])([A-Z])/, "\\1_\\2")
    |> String.replace("-", "_")
    |> String.downcase()
  end

  # ActiveSupport's default English inflections (active_support/inflections.rb),
  # most recent rule first, as the Inflector applies them
  @uncountable ~w(equipment information rice money species series fish sheep jeans police)
  @irregular [{"person", "people"}, {"man", "men"}, {"child", "children"}, {"sex", "sexes"}, {"move", "moves"}, {"zombie", "zombies"}]
  @plurals [
    {~r/$/, "s"},
    {~r/s$/i, "s"},
    {~r/^(ax|test)is$/i, "\\1es"},
    {~r/(octop|vir)us$/i, "\\1i"},
    {~r/(octop|vir)i$/i, "\\1i"},
    {~r/(alias|status)$/i, "\\1es"},
    {~r/(bu)s$/i, "\\1ses"},
    {~r/(buffal|tomat)o$/i, "\\1oes"},
    {~r/([ti])um$/i, "\\1a"},
    {~r/([ti])a$/i, "\\1a"},
    {~r/sis$/i, "ses"},
    {~r/(?:([^f])fe|([lr])f)$/i, "\\1\\2ves"},
    {~r/(hive)$/i, "\\1s"},
    {~r/([^aeiouy]|qu)y$/i, "\\1ies"},
    {~r/(x|ch|ss|sh)$/i, "\\1es"},
    {~r/(matr|vert|ind)(?:ix|ex)$/i, "\\1ices"},
    {~r/^(m|l)ouse$/i, "\\1ice"},
    {~r/^(m|l)ice$/i, "\\1ice"},
    {~r/^(ox)$/i, "\\1en"},
    {~r/^(oxen)$/i, "\\1"},
    {~r/(quiz)$/i, "\\1zes"}
  ]

  @doc "ActiveSupport's pluralize with the default English inflections"
  def pluralize(word) do
    cond do
      # (`/\b#{u}\Z/`: an underscore is a word character, so the whole word)
      word in @uncountable ->
        word

      irr = Enum.find(@irregular, fn {s, _} -> String.ends_with?(word, s) end) ->
        {s, p} = irr
        binary_part(word, 0, byte_size(word) - byte_size(s)) <> p

      true ->
        {re, rep} = @plurals |> Enum.reverse() |> Enum.find(fn {re, _} -> Regex.match?(re, word) end)
        Regex.replace(re, word, rep, global: false)
    end
  end
end
