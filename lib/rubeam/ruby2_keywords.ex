defmodule RuBEAM.Ruby2Keywords do
  @moduledoc """
  `ruby2_keywords def x(*args) = other(*args)`: keywords given to x reach `other` as
  keywords. Ruby marks the Hash they're collected in, and an array here can't carry
  a mark, so the method takes them apart instead:

      def x(*args, **__r2k) = other(*args, **__r2k)

  Anywhere else `args` is read, it has them as its last element, as in Ruby. A method
  that changes `args` is left as it is (they go on as a Hash).
  """
  @kw "__r2k"
  @hint "ruby2_keywords"

  @doc "a body's statements, the methods ruby2_keywords names there taken care of"
  def statements(stmts) do
    names = Enum.flat_map(stmts, &named/1)

    Enum.map(stmts, fn
      %{"type" => "def_node", "name" => n} = d when names != [] ->
        if n in names, do: method(d), else: d

      # `ruby2_keywords def x(*args)`
      %{"type" => "call_node", "receiver" => nil, "name" => @hint, "arguments" => %{"arguments" => [%{"type" => "def_node"} = d]} = args} = c ->
        %{c | "arguments" => %{args | "arguments" => [method(d)]}}

      st ->
        st
    end)
  end

  # `ruby2_keywords :x, :y`, also behind `if respond_to?(:ruby2_keywords, true)`
  defp named(%{"type" => "call_node", "receiver" => nil, "name" => @hint, "arguments" => %{"arguments" => as}}),
    do: for(%{"type" => t, "unescaped" => n} when t in ["symbol_node", "string_node"] <- as, do: n)

  defp named(%{"type" => "if_node", "statements" => %{"body" => b}, "predicate" => %{"name" => "respond_to?", "arguments" => %{"arguments" => [%{"unescaped" => @hint} | _]}}}),
    do: Enum.flat_map(b, &named/1)

  defp named(_), do: []

  @doc "one such method"
  def method(%{"parameters" => %{"rest" => %{"name" => rest}, "keyword_rest" => nil} = ps} = d) when is_binary(rest) do
    if ps["keywords"] in [nil, []] and not changed?(d["body"], rest) do
      l = d["line"]

      %{d | "parameters" => %{ps | "keyword_rest" => %{"type" => "keyword_rest_parameter_node", "name" => @kw, "line" => l}},
            "body" => pass(d["body"], rest)}
    else
      d
    end
  end

  def method(d), do: d

  # assigned, changed in place, or another variable of that name
  defp changed?(%{"type" => "local_variable" <> t, "name" => n}, n) when t != "_read_node", do: true
  defp changed?(%{"type" => "required_parameter_node", "name" => n}, n), do: true
  defp changed?(%{"type" => "rest_parameter_node", "name" => n}, n), do: true

  defp changed?(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "local_variable_read_node", "name" => n}} = c, n),
    do: RuBEAM.Mutation.mutator?(m) or changed?(Map.delete(c, "receiver"), n)

  defp changed?(%{} = m, n), do: Enum.any?(Map.values(m), &changed?(&1, n))
  defp changed?(l, n) when is_list(l), do: Enum.any?(l, &changed?(&1, n))
  defp changed?(_, _), do: false

  defp pass(%{"type" => "def_node"} = d, _), do: d

  # (the last argument: with keywords after it, Ruby too gives the Hash as it is)
  defp pass(%{"type" => "arguments_node", "arguments" => [_ | _] = as} = n, rest) do
    case List.last(as) do
      %{"type" => "splat_node", "expression" => %{"type" => "local_variable_read_node", "name" => ^rest}} = splat ->
        l = splat["line"]
        kw = %{"type" => "keyword_hash_node", "line" => l, "elements" => [%{"type" => "assoc_splat_node", "value" => read(@kw, l), "line" => l}]}
        %{n | "arguments" => pass(Enum.drop(as, -1), rest) ++ [splat, kw]}

      _ ->
        %{n | "arguments" => pass(as, rest)}
    end
  end

  # `__r2k.empty? ? args : args + [__r2k]`
  defp pass(%{"type" => "local_variable_read_node", "name" => rest, "line" => l} = r, rest) do
    call = fn recv, name, args -> %{"type" => "call_node", "receiver" => recv, "name" => name, "arguments" => args, "block" => nil, "safe_navigation" => false, "line" => l} end
    body = fn n -> %{"type" => "statements_node", "body" => [n], "line" => l} end
    whole = call.(r, "+", %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "array_node", "elements" => [read(@kw, l)], "line" => l}]})

    %{"type" => "if_node", "line" => l, "predicate" => call.(read(@kw, l), "empty?", nil), "statements" => body.(r),
      "subsequent" => %{"type" => "else_node", "line" => l, "statements" => body.(whole)}}
  end

  defp pass(%{} = n, rest), do: Map.new(n, fn {k, v} -> {k, pass(v, rest)} end)
  defp pass(l, rest) when is_list(l), do: Enum.map(l, &pass(&1, rest))
  defp pass(x, _), do: x

  defp read(n, l), do: %{"type" => "local_variable_read_node", "name" => n, "line" => l}
end
