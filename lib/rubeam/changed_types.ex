defmodule RuBEAM.ChangedTypes do
  @moduledoc """
  Values of Rails' own integer, string and boolean types are read, cast and bound natively (`RuBEAM.Native.Record`), by the
  type's name. In a program that changes one of these types (`ActiveModel::Type::String.prepend(M)`, or the class opened
  again), its methods have to be asked: those calls answer there what they do for any other type, and Rails' way runs.
  """
  alias RuBEAM.Loader

  # (register_columns: no compiled reader, so each asks Rails')
  @natives ~w(bind casted_binds cast_rows register_columns)
  @readers ~w(value_at value_named)
  @types ~w(Value ImmutableString String Text Boolean Integer BigInteger SQLite3Integer)
  @changers ~w(prepend include class_eval class_exec define_method alias_method remove_method undef_method send)

  def run(stmts), do: if(changed?(stmts, []), do: rails_way(stmts), else: stmts)

  defp changed?(l, lex) when is_list(l), do: Enum.any?(l, &changed?(&1, lex))

  defp changed?(%{"type" => t, "constant_path" => path, "body" => body} = n, lex) when t in ["class_node", "module_node"] do
    # (two names deep are enough to know one of these)
    lex = [path_name(path) | lex]
    (body != nil and type?(lex) and not rails?(n["line"])) or changed?(body, lex)
  end

  defp changed?(%{"type" => "call_node", "name" => n, "receiver" => %{"type" => "constant_path_node"} = r} = c, lex) when n in @changers,
    do: type?([path_name(r)]) or changed?(c["arguments"], lex) or changed?(c["block"], lex)

  defp changed?(%{} = n, lex), do: Enum.any?(n, fn {_, v} -> (is_map(v) or is_list(v)) and changed?(v, lex) end)
  defp changed?(_, _), do: false

  defp type?(lex) do
    names = lex |> Enum.reverse() |> Enum.join("::") |> String.split("::", trim: true)
    hd(names) in ["ActiveModel", "ActiveRecord"] and List.last(names) in @types
  end

  defp path_name(path), do: RuBEAM.Compiler.Namespaces.path_name(path) || "?"

  # their definitions, and RuBEAM's patches of them
  defp rails?(l) do
    case Loader.decode_line(l) do
      {file, _} when is_binary(file) -> String.contains?(file, ["/activemodel", "/activerecord"])
      _ -> true
    end
  end

  defp rails_way(l) when is_list(l), do: Enum.map(l, &rails_way/1)

  defp rails_way(%{"type" => "call_node", "name" => "__native__", "line" => l, "arguments" => %{"arguments" => [%{"unescaped" => "Record"}, %{"unescaped" => f} | _]}}) when f in @natives,
    do: %{"type" => "nil_node", "line" => l}

  defp rails_way(%{"type" => "call_node", "name" => "__native__", "line" => l, "arguments" => %{"arguments" => [%{"unescaped" => "Record"}, %{"unescaped" => f} | _]}}) when f in @readers,
    do: %{"type" => "symbol_node", "unescaped" => "__rubeam_fallback__", "line" => l}

  defp rails_way(%{} = n), do: Map.new(n, fn {k, v} -> {k, if(is_map(v) or is_list(v), do: rails_way(v), else: v)} end)
  defp rails_way(x), do: x
end
