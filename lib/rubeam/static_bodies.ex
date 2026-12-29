defmodule RuBEAM.StaticBodies do
  @moduledoc """
  What a module's body decides as it runs, where the classes are made when compiling:

    * `parent = const_defined?(:AbstractAdapter) ? AbstractAdapter : Object; class SidekiqAdapter < parent`:
      a superclass held in a local is what the local stands for: a constant, or one of two
      by whether the program has a constant (with every file loaded).
    * `remove_const(:X) if const_defined?(:X)` before a `class X` that is the program's only
      one: there's nothing to remove.
  """
  alias RuBEAM.Compiler.Namespaces

  def run(%{"statements" => %{"body" => body} = st} = ast) when is_list(body) do
    if Enum.any?(body, &decides?/1),
      do: %{ast | "statements" => %{st | "body" => bodies(body, [], names(body, [], %{}))}},
      else: ast
  end

  def run(ast), do: ast

  defp decides?(%{"type" => "class_node", "superclass" => %{"type" => "local_variable_read_node"}}), do: true
  defp decides?(%{"type" => t, "body" => %{"body" => b}}) when t in ["class_node", "module_node"] and is_list(b), do: Enum.any?(b, &decides?/1)
  defp decides?(st), do: removed(st) != nil

  defp removed(%{"type" => "if_node", "subsequent" => nil, "predicate" => %{"type" => "call_node", "name" => "const_defined?", "receiver" => nil, "arguments" => %{"arguments" => [%{"unescaped" => c}]}},
                 "statements" => %{"body" => [%{"type" => "call_node", "name" => "remove_const", "receiver" => nil, "arguments" => %{"arguments" => [%{"unescaped" => c}]}}]}}), do: c

  defp removed(_), do: nil

  defp bodies(stmts, lex, known) do
    stmts =
      Enum.reject(stmts, fn st ->
        c = removed(st)
        c != nil and Enum.any?(stmts, &(&1["type"] == "class_node" and name(&1) == c)) and known[Enum.join(Enum.reverse([c | lex]), "::")] == 1
      end)

    {stmts, _} =
      Enum.map_reduce(stmts, %{}, fn st, locals ->
        case st do
          %{"type" => "local_variable_write_node", "name" => n, "value" => v} ->
            {st, Map.put(locals, n, constant(v, lex, known))}

          %{"type" => t} when t in ["class_node", "module_node"] ->
            sup = st["superclass"]
            st = if sup["type"] == "local_variable_read_node" and locals[sup["name"]] != nil, do: %{st | "superclass" => locals[sup["name"]]}, else: st
            {inner(st, lex, known), locals}

          _ ->
            {st, locals}
        end
      end)

    stmts
  end

  defp inner(%{"body" => %{"body" => b} = body} = st, lex, known) when is_list(b),
    do: if(Enum.any?(b, &decides?/1), do: %{st | "body" => %{body | "body" => bodies(b, [name(st) | lex], known)}}, else: st)

  defp inner(st, _, _), do: st

  defp constant(%{"type" => t} = v, _, _) when t in ["constant_read_node", "constant_path_node"], do: v

  defp constant(%{"type" => "if_node", "predicate" => %{"type" => "call_node", "name" => "const_defined?", "receiver" => r, "arguments" => %{"arguments" => [%{"unescaped" => c} | _]}},
                  "statements" => %{"body" => [yes]}, "subsequent" => %{"statements" => %{"body" => [no]}}}, lex, known)
       when r == nil or :erlang.map_get("type", r) == "self_node" do
    # (as const_defined? looks: in the module, then at the top)
    here = Enum.join(Enum.reverse([c | lex]), "::")
    constant(if(is_map_key(known, here) or is_map_key(known, c) or RuBEAM.Values.core_const?(c), do: yes, else: no), lex, known)
  end

  defp constant(_, _, _), do: nil

  # the full names of the program's classes, modules and constants, and how often each is written
  defp names(stmts, lex, acc) when is_list(stmts) do
    Enum.reduce(stmts, acc, fn
      %{"type" => t} = st, acc when t in ["class_node", "module_node"] ->
        acc = Map.update(acc, Enum.join(Enum.reverse([name(st) | lex]), "::"), 1, &(&1 + 1))
        names((st["body"] && st["body"]["body"]) || [], [name(st) | lex], acc)

      %{"type" => "constant_write_node", "name" => n}, acc ->
        Map.update(acc, Enum.join(Enum.reverse([n | lex]), "::"), 1, &(&1 + 1))

      _, acc ->
        acc
    end)
  end

  defp names(_, _, acc), do: acc

  defp name(st), do: Namespaces.path_name(st["constant_path"]) || st["name"]
end
