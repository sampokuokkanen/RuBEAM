defmodule RuBEAM.Noticed do
  @moduledoc """
  Noticed gives each notifier a class for its notifications, made with Class.new as the notifier is
  inherited, and `notification_methods do … end` adds methods to it. Both are written out here, in the
  notifier's body:

      class CommentNotifier < ApplicationNotifier
        class Notification < ::ApplicationNotifier::Notification
          def message = "…"
        end
      end

  (shims/patches/noticed has the gem's `inherited` without it.)
  """
  alias RuBEAM.Compiler.Namespaces

  @roots %{"Noticed::Event" => "Noticed::Notification", "Noticed::Ephemeral" => "Noticed::Ephemeral::Notification"}

  @doc "The program's statements, once all its files are there"
  def run(%{"type" => "statements_node", "body" => stmts} = b) do
    classes = classes(stmts, [], %{})

    if is_map_key(classes, "Noticed::Event") do
      # (the top-level Notification of a program that has one, which the gem finds first)
      roots = if is_map_key(classes, "Notification"), do: Map.put(@roots, "Noticed::Event", "Notification"), else: @roots
      %{b | "body" => Enum.map(stmts, &within(&1, "", {classes, roots}))}
    else
      b
    end
  end

  def run(other), do: other

  # full name -> {its superclass as it's written, the scopes around it, innermost first (`module A::B` is one)}
  defp classes(stmts, lex, acc) when is_list(stmts), do: Enum.reduce(stmts, acc, &classes(&1, lex, &2))

  defp classes(%{"type" => t, "constant_path" => cp} = n, lex, acc) when t in ["class_node", "module_node"] do
    full = name(cp, List.first(lex) || "")
    acc = if t == "class_node", do: Map.update(acc, full, {n["superclass"], lex}, fn {s, l} -> if s, do: {s, l}, else: {n["superclass"], lex} end), else: acc
    classes((n["body"] && n["body"]["body"]) || [], [full | lex], acc)
  end

  defp classes(_, _, acc), do: acc

  defp name(cp, outer) do
    n = String.trim_leading(Namespaces.path_name(cp) || "?", "::")
    if outer == "" or Namespaces.rooted?(cp), do: n, else: outer <> "::" <> n
  end

  # the class a notifier inherits from, or nil when it's no notifier
  defp parent(full, {classes, roots} = all, seen \\ []) do
    with {%{} = sup, lex} <- classes[full], false <- full in seen or is_map_key(roots, full),
         path when path != nil <- Namespaces.path_name(sup) do
      # (the scopes around it, then the superclasses of the innermost one)
      around = if Namespaces.rooted?(sup), do: [], else: lex ++ superclasses(List.first(lex), classes, [])
      found = Enum.find(Enum.map(around, &(&1 <> "::" <> path)) ++ [String.trim_leading(path, "::")], &is_map_key(classes, &1))
      if found && (is_map_key(roots, found) or parent(found, all, [full | seen]) != nil), do: found
    else
      _ -> nil
    end
  end

  defp superclasses(full, classes, seen) do
    with {%{} = sup, lex} <- classes[full], false <- full in seen, path when path != nil <- Namespaces.path_name(sup) do
      around = if Namespaces.rooted?(sup), do: [], else: lex

      case Enum.find(Enum.map(around, &(&1 <> "::" <> path)) ++ [String.trim_leading(path, "::")], &is_map_key(classes, &1)) do
        nil -> []
        up -> [up | superclasses(up, classes, [full | seen])]
      end
    else
      _ -> []
    end
  end

  defp within(%{"type" => t, "constant_path" => cp, "body" => b} = n, outer, all) when t in ["class_node", "module_node"] do
    full = name(cp, outer)
    stmts = (b && b["body"]) || []
    stmts = Enum.map(stmts, &within(&1, full, all))

    stmts =
      case t == "class_node" && parent(full, all) do
        up when is_binary(up) -> notifier(stmts, n, full, Map.get(elem(all, 1), up, up <> "::Notification"))
        _ -> stmts
      end

    if stmts == [] and b == nil, do: n, else: %{n | "body" => %{"type" => "statements_node", "line" => (b && b["line"]) || n["line"], "body" => stmts}}
  end

  defp within(n, _, _), do: n

  # (a file for the class, comment_notifier/notification.rb, is one that Ruby never loads: the gem has
  # set the constant by then. Loaded, it would be a mismatch of superclasses. In any other file, support/notification.rb
  # too, it's the class opened again)
  defp notifier([%{"type" => "class_node", "name" => "Notification", "superclass" => %{} = s} = c], %{"superclass" => nil} = n, full, sup) do
    {file, _} = RuBEAM.Loader.decode_line(n["line"])

    cond do
      not autoloaded?(file, full) -> [c]
      String.trim_leading(Namespaces.path_name(s) || "", "::") == sup -> [notification(s["line"], sup, [])]
      true -> []
    end
  end

  defp notifier(stmts, n, _full, sup) do
    own = if n["superclass"], do: [notification(n["line"], sup, [])], else: []

    own ++
      Enum.map(stmts, fn
        %{"type" => "call_node", "receiver" => nil, "name" => "notification_methods", "block" => %{"parameters" => nil, "body" => added}} = c ->
          notification(c["line"], sup, (added && added["body"]) || [])

        st ->
          st
      end)
  end

  # (without underscores: an application's acronyms aren't known here)
  defp autoloaded?(nil, _), do: false
  defp autoloaded?(file, full),
    do: String.ends_with?(String.replace(file, "_", ""), "/" <> (full |> String.replace("::", "/") |> String.downcase()) <> "/notification.rb")

  defp notification(l, sup, body) do
    path = sup |> String.split("::") |> Enum.reduce(nil, &%{"type" => "constant_path_node", "parent" => &2, "name" => &1, "line" => l})

    %{"type" => "class_node", "name" => "Notification", "line" => l, "superclass" => path,
      "constant_path" => %{"type" => "constant_read_node", "name" => "Notification", "line" => l},
      "body" => %{"type" => "statements_node", "line" => l, "body" => body}}
  end
end
