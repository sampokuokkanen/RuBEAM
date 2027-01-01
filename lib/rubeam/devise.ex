defmodule RuBEAM.Devise do
  @moduledoc """
  `devise :confirmable, :lockable, unlock_in: 1.hour` in a model, written out as what it does in Ruby
  (Devise::Models#devise): each module's class methods, the settings it knows, the module, in Devise's order.
  Ruby finds the modules by their names as the model loads; here a class's modules are those its source names,
  and a file nothing names isn't loaded.

  A call with anything else in it (a module that isn't Devise's, a computed name) stays a call.
  """

  # in the order of Devise::ALL: {the module, the settings it adds}. Every one but trackable has class methods
  @modules [
    database_authenticatable: ~w(pepper stretches send_email_changed_notification send_password_change_notification),
    rememberable: ~w(remember_for extend_remember_period rememberable_options expire_all_remember_me_on_sign_out),
    omniauthable: ~w(omniauth_providers),
    recoverable: ~w(reset_password_keys reset_password_within sign_in_after_reset_password),
    registerable: ~w(sign_in_after_change_password),
    validatable: ~w(email_regexp password_length),
    confirmable: ~w(allow_unconfirmed_access_for confirmation_keys reconfirmable confirm_within),
    lockable: ~w(maximum_attempts lock_strategy unlock_strategy unlock_in unlock_keys last_attempt_warning),
    timeoutable: ~w(timeout_in),
    trackable: []
  ]
  @names Enum.map(@modules, fn {m, _} -> Atom.to_string(m) end)

  @doc "The file's tree with its `devise` calls written out"
  def written_out(%{"type" => "statements_node", "body" => body} = n) when is_list(body), do: %{n | "body" => Enum.flat_map(body, &statement/1)}
  def written_out(%{} = n), do: Map.new(n, fn {k, v} -> {k, written_out(v)} end)
  def written_out(l) when is_list(l), do: Enum.map(l, &written_out/1)
  def written_out(x), do: x

  defp statement(%{"type" => "call_node", "receiver" => nil, "name" => "devise", "block" => nil, "arguments" => %{"arguments" => [_ | _] = args}} = call) do
    {names, rest} = Enum.split_while(args, &(&1["type"] == "symbol_node"))
    names = Enum.map(names, & &1["unescaped"])

    case {names -- @names, settings(rest)} do
      {[], given} when names != [] and is_list(given) -> includes(names, given, call["line"])
      _ -> [call]
    end
  end

  defp statement(st), do: [written_out(st)]

  defp settings([]), do: []

  defp settings([%{"type" => t, "elements" => els}]) when t in ["keyword_hash_node", "hash_node"] do
    given = for %{"type" => "assoc_node", "key" => %{"type" => "symbol_node", "unescaped" => k}, "value" => %{} = v} <- els, do: {k, v}
    if length(given) == length(els), do: given
  end

  defp settings(_), do: nil

  defp includes(names, given, l) do
    models = &const(["Devise", "Models" | &1], l)
    chosen = Enum.filter(@modules, fn {m, _} -> Atom.to_string(m) in names end)

    {each, left} =
      Enum.flat_map_reduce(chosen, given, fn {m, knows}, given ->
        module = Macro.camelize(Atom.to_string(m))
        {its, given} = Enum.split_with(given, fn {k, _} -> k in knows end)
        class_methods = if m == :trackable, do: [], else: [call(nil, "extend", [models.([module, "ClassMethods"])], l)]
        {class_methods ++ Enum.map(its, &set(&1, l)) ++ [call(nil, "include", [models.([module])], l)], given}
      end)

    all = for {m, _} <- chosen, do: %{"type" => "symbol_node", "unescaped" => Atom.to_string(m), "line" => l}
    kept = call(self_node(l), "devise_modules", nil, l)

    # (Devise::Orm includes this one, in a model of Active Record's)
    [call(nil, "include", [const(["Devise", "Orm", "DirtyTrackingActiveRecordMethods"], l)], l), call(nil, "include", [models.(["Authenticatable"])], l)] ++
      each ++
      [set({"devise_modules", call(kept, "|", [%{"type" => "array_node", "elements" => all, "line" => l}], l)}, l)] ++
      Enum.map(left, &set(&1, l))
  end

  defp set({name, value}, l), do: call(self_node(l), name <> "=", [value], l)
  defp self_node(l), do: %{"type" => "self_node", "line" => l}

  defp call(on, name, args, l) do
    %{"type" => "call_node", "receiver" => on, "name" => name, "block" => nil, "line" => l, "safe_navigation" => false,
      "arguments" => args && %{"type" => "arguments_node", "arguments" => args, "line" => l}}
  end

  defp const(names, l), do: Enum.reduce(names, nil, &%{"type" => "constant_path_node", "parent" => &2, "name" => &1, "line" => l})
end
