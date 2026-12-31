defmodule RuBEAM.FriendlyId do
  @moduledoc """
  `extend FriendlyId` and `friendly_id :title, use: [:slugged, :history]` in a model, written out as what they do in
  Ruby: the modules `use` names, included in the class. FriendlyId finds them by name as the model loads and includes
  them in the class it's given, which is too late for a compiled class.

  The settings, validations and callbacks stay the gem's, as the call runs (shims/patches/friendly_id/). A module that
  only the running program knows raises there.
  """

  # {the module, what it needs first}. (:finders changes the class of every relation of the model: the patch raises)
  @modules %{"slugged" => [], "history" => ["slugged"], "scoped" => ["slugged"], "sequentially_slugged" => ["slugged"],
             "simple_i18n" => ["slugged"], "reserved" => []}

  @doc "The file's tree with its calls written out"
  def written_out(%{"type" => "statements_node", "body" => body} = n) when is_list(body), do: %{n | "body" => Enum.flat_map(body, &statement/1)}
  def written_out(%{} = n), do: Map.new(n, fn {k, v} -> {k, written_out(v)} end)
  def written_out(l) when is_list(l), do: Enum.map(l, &written_out/1)
  def written_out(x), do: x

  defp statement(%{"type" => "call_node", "receiver" => nil, "name" => n, "block" => nil, "arguments" => %{"arguments" => [%{"type" => t} = m]}} = call)
       when n in ["extend", "include"] and t in ["constant_read_node", "constant_path_node"] do
    if String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(m) || "", "::") == "FriendlyId",
      do: source("extend FriendlyId::Base\ninclude FriendlyId::Model\nFriendlyId.extended(self)", call["line"]),
      else: [call]
  end

  defp statement(%{"type" => "call_node", "receiver" => nil, "name" => "friendly_id", "arguments" => args} = call) do
    given = (args && args["arguments"]) || []
    opts = for %{"type" => t, "elements" => els} when t in ["keyword_hash_node", "hash_node"] <- given, %{"key" => %{"unescaped" => k}} = e <- els, into: %{}, do: {k, e["value"]}
    used = names(opts["use"]) ++ used_in(call["block"])

    if used == [] do
      [call]
    else
      all = used |> Enum.flat_map(&(Map.get(@modules, &1, []) ++ [&1])) |> Enum.uniq() |> Enum.filter(&is_map_key(@modules, &1))
      includes = Enum.map_join(all, "\n", &"include FriendlyId::#{module(&1)}")
      l = call["line"]

      slugs =
        if "history" in all do
          source(~s|has_many :slugs, -> { order(id: :desc) }, as: :sluggable, dependent: :destroy, class_name: "FriendlyId::Slug"|, l)
          |> Enum.map(&dependent(&1, opts["dependent"]))
        else
          []
        end

      source(includes, l) ++ slugs ++ [call]
    end
  end

  defp statement(st), do: [written_out(st)]

  defp module("simple_i18n"), do: "SimpleI18n"
  defp module(name), do: Macro.camelize(name)

  defp names(%{"type" => t, "unescaped" => s}) when t in ["symbol_node", "string_node"], do: [s]
  defp names(%{"type" => "array_node", "elements" => els}), do: Enum.flat_map(els, &names/1)
  defp names(_), do: []

  # `friendly_id :title do |config| config.use :slugged end`
  defp used_in(%{"type" => "call_node", "name" => "use", "receiver" => %{"type" => "local_variable_read_node"}, "arguments" => %{"arguments" => args}}), do: Enum.flat_map(args, &names/1)
  defp used_in(%{} = n), do: Enum.flat_map(n, fn {_, v} -> used_in(v) end)
  defp used_in(l) when is_list(l), do: Enum.flat_map(l, &used_in/1)
  defp used_in(_), do: []

  defp dependent(n, given) when given == nil or :erlang.map_get("type", given) == "nil_node", do: n

  defp dependent(%{"arguments" => %{"arguments" => args} = as} = n, given) do
    args =
      Enum.map(args, fn
        %{"type" => "keyword_hash_node", "elements" => els} = kw ->
          %{kw | "elements" => Enum.map(els, &if(&1["key"]["unescaped"] == "dependent", do: %{&1 | "value" => given}, else: &1))}

        a ->
          a
      end)

    %{n | "arguments" => %{as | "arguments" => args}}
  end

  defp source(src, l), do: RuBEAM.Parser.parse_string!(src, "friendly_id")["statements"]["body"] |> lines(l)

  defp lines(%{} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, lines(v, l)} end)
  defp lines(list, l) when is_list(list), do: Enum.map(list, &lines(&1, l))
  defp lines(x, _), do: x
end
