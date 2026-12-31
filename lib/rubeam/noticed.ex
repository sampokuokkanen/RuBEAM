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
    classes = classes(stmts, "", %{})

    if is_map_key(classes, "Noticed::Event") do
      # (the top-level Notification of a program that has one, which the gem finds first)
      roots = if is_map_key(classes, "Notification"), do: Map.put(@roots, "Noticed::Event", "Notification"), else: @roots
      %{b | "body" => Enum.map(stmts, &within(&1, "", {classes, roots}))}
    else
      b
    end
  end

  def run(other), do: other

  # full name -> {its superclass as it's written, the names around it}
  defp classes(stmts, outer, acc) when is_list(stmts), do: Enum.reduce(stmts, acc, &classes(&1, outer, &2))

  defp classes(%{"type" => t, "constant_path" => cp} = n, outer, acc) when t in ["class_node", "module_node"] do
    full = name(cp, outer)
    acc = if t == "class_node", do: Map.update(acc, full, {n["superclass"], outer}, fn {s, o} -> if s, do: {s, o}, else: {n["superclass"], outer} end), else: acc
    classes((n["body"] && n["body"]["body"]) || [], full, acc)
  end

  defp classes(_, _, acc), do: acc

  defp name(cp, outer) do
    n = String.trim_leading(Namespaces.path_name(cp) || "?", "::")
    if outer == "" or Namespaces.rooted?(cp), do: n, else: outer <> "::" <> n
  end

  # the class a notifier inherits from, or nil when it's no notifier
  defp parent(full, {classes, roots} = all, seen \\ []) do
    with {%{} = sup, outer} <- classes[full], false <- full in seen or is_map_key(roots, full),
         path when path != nil <- Namespaces.path_name(sup) do
      around = if Namespaces.rooted?(sup), do: [], else: outer |> String.split("::", trim: true) |> Enum.scan(&(&2 <> "::" <> &1)) |> Enum.reverse()
      found = Enum.find(Enum.map(around, &(&1 <> "::" <> path)) ++ [String.trim_leading(path, "::")], &is_map_key(classes, &1))
      if found && (is_map_key(roots, found) or parent(found, all, [full | seen]) != nil), do: found
    else
      _ -> nil
    end
  end

  defp within(%{"type" => t, "constant_path" => cp, "body" => b} = n, outer, all) when t in ["class_node", "module_node"] do
    full = name(cp, outer)
    stmts = (b && b["body"]) || []
    stmts = Enum.map(stmts, &within(&1, full, all))

    stmts =
      case t == "class_node" && parent(full, all) do
        up when is_binary(up) -> notifier(stmts, n, Map.get(elem(all, 1), up, up <> "::Notification"))
        _ -> stmts
      end

    if stmts == [] and b == nil, do: n, else: %{n | "body" => %{"type" => "statements_node", "line" => (b && b["line"]) || n["line"], "body" => stmts}}
  end

  defp within(n, _, _), do: n

  # (a file for the class, comment_notifier/notification.rb, is one that Ruby never loads: the gem has
  # set the constant by then. Loaded, it would be a mismatch of superclasses)
  defp notifier([%{"type" => "class_node", "name" => "Notification", "superclass" => %{} = s}], %{"superclass" => nil}, sup) when sup != nil do
    if String.trim_leading(Namespaces.path_name(s) || "", "::") == sup, do: [notification(s["line"], sup, [])], else: []
  end

  defp notifier(stmts, n, sup) do
    own = if n["superclass"], do: [notification(n["line"], sup, [])], else: []

    own ++
      Enum.map(stmts, fn
        %{"type" => "call_node", "receiver" => nil, "name" => "notification_methods", "block" => %{"parameters" => nil, "body" => %{"body" => added}}} = c ->
          notification(c["line"], sup, added)

        st ->
          st
      end)
  end

  defp notification(l, sup, body) do
    path = sup |> String.split("::") |> Enum.reduce(nil, &%{"type" => "constant_path_node", "parent" => &2, "name" => &1, "line" => l})

    %{"type" => "class_node", "name" => "Notification", "line" => l, "superclass" => path,
      "constant_path" => %{"type" => "constant_read_node", "name" => "Notification", "line" => l},
      "body" => %{"type" => "statements_node", "line" => l, "body" => body}}
  end
end
