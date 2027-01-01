defmodule RuBEAM.AssociationMethods do
  @moduledoc """
  `has_many :memberships do def grant_to(users) … end end`, and
  `has_many :memberships, extend: Granting`: methods of the association.

  Rails makes a module of the block at run time and extends each proxy with it.
  Here the module, and a CollectionProxy with it included, are classes of the
  program, written before the `has_many` in the model's body:

      module MembershipsAssociationExtension; def grant_to(users) … end; end
      class MembershipsAssociationProxy < ActiveRecord::Associations::CollectionProxy
        include MembershipsAssociationExtension
      end
      ActiveRecord::Associations::CollectionProxy.rubeam_extended(self, :memberships, MembershipsAssociationProxy)
      has_many :memberships

  CollectionProxy.create (shims/patches) uses that class for the association.

  `has_many :posts, after_add: :note`: the class attributes that Rails names as it runs are
  declared before it.

  `has_and_belongs_to_many :tags`: the model of the join table, which Rails makes with
  Class.new, is written out too, and its builder (shims/patches) takes that one:

      class HABTM_Tags < ActiveRecord::Base
        extend ActiveRecord::Associations::Builder::HasAndBelongsToMany::JoinModel
      end
  """
  alias RuBEAM.Compiler.Namespaces

  def run(%{"type" => "statements_node", "body" => stmts} = b), do: %{b | "body" => Enum.map(stmts, &in_class/1)}
  def run(other), do: other

  defp in_class(%{"type" => t, "body" => %{"type" => "statements_node", "body" => stmts} = b} = n) when t in ["class_node", "module_node"] do
    stmts = Enum.flat_map(stmts, fn st -> if t == "class_node", do: association(in_class(st)), else: [in_class(st)] end)
    %{n | "body" => %{b | "body" => stmts}}
  end

  # (a concern's `included do … end`, whose statements each class that includes it gets)
  defp in_class(%{"type" => "call_node", "receiver" => nil, "name" => "included", "block" => %{"parameters" => nil, "body" => %{"type" => "statements_node", "body" => stmts} = b} = blk} = c),
    do: %{c | "block" => %{blk | "body" => %{b | "body" => Enum.flat_map(stmts, &association/1)}}}

  defp in_class(n), do: n

  defp association(%{"type" => "call_node", "receiver" => nil, "name" => "has_and_belongs_to_many", "line" => l,
                     "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => name} | _]}} = c) do
    join =
      """
      class HABTM_#{Macro.camelize(name)} < ::ActiveRecord::Base
        extend ::ActiveRecord::Associations::Builder::HasAndBelongsToMany::JoinModel
      end
      """

    parsed(join, l) ++ callbacks(c) ++ with_methods(c)
  end

  defp association(%{"type" => "call_node", "receiver" => nil, "name" => "has_many"} = c), do: callbacks(c) ++ with_methods(c)
  defp association(st), do: [st]

  # `has_many :posts, after_add: :x`: Rails keeps those in a class_attribute it names as it runs
  defp callbacks(%{"line" => l, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => name} | rest]}}) do
    for %{"type" => "keyword_hash_node", "elements" => els} <- rest,
        %{"key" => %{"unescaped" => cb}} when cb in ~w(before_add after_add before_remove after_remove) <- els,
        st <- parsed("class_attribute :#{cb}_for_#{name}, instance_accessor: false, instance_predicate: false", l),
        do: st
  end

  defp callbacks(_), do: []

  defp with_methods(%{"type" => "call_node", "receiver" => nil, "line" => l,
                     "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => name} | rest]} = args} = c) do
    {mods, rest} = extend_option(rest)
    mods = Enum.uniq(mods ++ scope_modules(rest))

    block =
      case c["block"] do
        %{"type" => "block_node", "parameters" => nil, "body" => %{"type" => "statements_node", "body" => defs}} -> defs
        _ -> nil
      end

    if mods == [] and block == nil do
      [c]
    else
      base = Macro.camelize(name)
      own = if block, do: ["#{base}AssociationExtension"], else: []
      included = Enum.map_join(own ++ mods, "\n", &"include #{&1}")

      made =
        """
        #{if block, do: "module #{hd(own)}\nend"}
        class #{base}AssociationProxy < ::ActiveRecord::Associations::CollectionProxy
          #{included}
        end
        ::ActiveRecord::Associations::CollectionProxy.rubeam_extended(self, :#{name}, #{base}AssociationProxy)
        """
        |> parsed(l)
        |> Enum.map(fn
          %{"type" => "module_node"} = m -> %{m | "body" => %{"type" => "statements_node", "line" => l, "body" => block}}
          st -> st
        end)

      made ++ [%{c | "block" => if(block, do: nil, else: c["block"]), "arguments" => %{args | "arguments" => [hd(args["arguments"]) | rest]}}]
    end
  end

  defp with_methods(st), do: [st]

  # `has_many :posts, -> { order(:id).extending(Totals) }`: the proxy has them too
  defp scope_modules(args), do: for(%{"type" => "lambda_node", "body" => b} <- args, m <- extendings(b), do: m)

  defp extendings(%{"type" => "call_node", "name" => "extending", "arguments" => %{"arguments" => mods}} = c),
    do: extendings(c["receiver"]) ++ for(m <- mods, name = Namespaces.path_name(m), do: name)

  defp extendings(%{} = n), do: n |> Map.values() |> Enum.flat_map(&extendings/1)
  defp extendings(l) when is_list(l), do: Enum.flat_map(l, &extendings/1)
  defp extendings(_), do: []

  defp parsed(src, l), do: src |> RuBEAM.Parser.parse_string!("(association methods)") |> get_in(["statements", "body"]) |> reline(l)

  # {the modules of `extend: A` or `extend: [A, B]`, the arguments without it}
  defp extend_option(args) do
    Enum.reduce(args, {[], []}, fn
      %{"type" => "keyword_hash_node", "elements" => els} = kw, {mods, out} ->
        {ext, els} = Enum.split_with(els, &match?(%{"key" => %{"unescaped" => "extend"}}, &1))
        named = for %{"value" => v} <- ext, m <- if(v["type"] == "array_node", do: v["elements"], else: [v]), do: Namespaces.path_name(m)

        cond do
          # (computed: left as it is, and Rails' extend raises)
          nil in named -> {mods, out ++ [kw]}
          els == [] -> {mods ++ named, out}
          true -> {mods ++ named, out ++ [%{kw | "elements" => els}]}
        end

      a, {mods, out} ->
        {mods, out ++ [a]}
    end)
  end

  defp reline(%{} = n, l), do: Map.new(n, fn {k, v} -> {k, if(k == "line", do: l, else: reline(v, l))} end)
  defp reline(list, l) when is_list(list), do: Enum.map(list, &reline(&1, l))
  defp reline(x, _), do: x
end
