defmodule RuBEAM.Compiler.Constructors do
  @moduledoc """
  `super` in an `initialize`, written out where the constructor it reaches only
  sets instance variables:

      module UrlFor
        def initialize(...)        # a controller's constructor goes through six
          super                    # modules' like this one
          @_url_options = nil
        end
      end

  Each step took the arguments apart and put them together again for the next,
  and found that one through the object. What the chain does is known here: the
  assignments, in order. They become the first constructor's own, and those next
  to each other are one write (Compiler.merge_ivar_puts).

  Only constructors made of nothing but assignments of literals and of their own
  parameters are written out, and calls of `super` that are statements of their
  own. One that forwards whatever it's given (`*`, `...`) to a constructor that
  takes nothing takes nothing itself then, and so raises the same ArgumentError.
  """
  @literals ~w(nil_node true_node false_node integer_node float_node symbol_node string_node)

  @doc "The program's classes (name => info), each with its `initialize` written out"
  def run(classes) do
    subs = subclasses(classes)

    Map.new(classes, fn
      {name, %{methods: %{"initialize" => d}} = info} -> {name, put_in(info.methods["initialize"], flat(d, info, classes, subs))}
      other -> other
    end)
  end

  defp subclasses(classes) do
    for {name, _} <- classes, up <- chain(classes, name), reduce: %{} do
      acc -> Map.update(acc, up.name, [name], &[name | &1])
    end
  end

  defp chain(classes, name) do
    case classes[name] do
      nil -> []
      info -> [info | chain(classes, info.sup)]
    end
  end

  defp flat(%{"body" => %{"type" => "statements_node", "body" => stmts} = body} = d, info, classes, subs) do
    params = shape(d["parameters"])
    names = rest_names(d["parameters"])

    {out, closed?} =
      Enum.flat_map_reduce(stmts, false, fn st, closed? ->
        with args when args != nil <- super_args(st, params, names),
             {:ok, writes, zero?} <- target(st, args, info, classes, []) do
          {writes, closed? or (args == :rest and zero?)}
        else
          _ -> {[setter(st, info, classes, subs)], closed?}
        end
      end)

    cond do
      not closed? -> %{d | "body" => %{body | "body" => out}}
      # (what it was given is looked at too: left as it was)
      uses?(out, names) -> d
      true -> %{d | "body" => %{body | "body" => out}, "parameters" => %{d["parameters"] | "rest" => nil, "keyword_rest" => nil}}
    end
  end

  defp flat(d, _info, _classes, _subs), do: d

  # The assignments `def` makes when it's given args (nodes, or :rest: whatever
  # came), and whether it takes no arguments at all
  # (one with a signature checks what it's given)
  defp writes(%{"signature" => sig}, _, _, _, _) when sig != nil, do: nil
  defp writes(%{"body" => nil} = d, args, _info, _classes, _seen), do: with({:ok, _, zero?} <- bind(d, args), do: {:ok, [], zero?})

  defp writes(%{"body" => %{"type" => "statements_node", "body" => stmts}} = d, args, info, classes, seen) do
    with {:ok, given, zero?} <- bind(d, args) do
      params = shape(d["parameters"])
      names = rest_names(d["parameters"])

      Enum.reduce_while(stmts, {:ok, [], zero?}, fn st, {:ok, acc, zero?} ->
        case st do
          %{"type" => "instance_variable_write_node", "value" => v} ->
            case value(v, given) do
              nil -> {:halt, nil}
              v -> {:cont, {:ok, acc ++ [%{st | "value" => v}], zero?}}
            end

          _ ->
            with passed when passed != nil <- super_args(st, params, names),
                 passed = if(passed == :rest, do: args, else: Enum.map(passed, &value(&1, given))),
                 false <- is_list(passed) and nil in passed,
                 {:ok, more, z?} <- target(st, passed, info, classes, seen) do
              {:cont, {:ok, acc ++ more, zero? or (passed == :rest and z?)}}
            else
              _ -> {:halt, nil}
            end
        end
      end)
    end
  end

  defp writes(_, _, _, _, _), do: nil

  # {:ok, name => argument, takes none?}
  defp bind(d, args) do
    ps = shape(d["parameters"])
    rest? = rest_names(d["parameters"]) != []

    cond do
      not ps.plain? -> nil
      rest? -> if ps.req == [], do: {:ok, %{}, false}
      args == :rest -> if ps.req == [], do: {:ok, %{}, true}
      length(args) == length(ps.req) -> {:ok, Map.new(Enum.zip(ps.req, args)), args == []}
      true -> nil
    end
  end

  # the names of the required parameters, and whether there are only those (and
  # perhaps `*rest`, `**kw` and `&block`)
  defp shape(nil), do: %{req: [], plain?: true}

  defp shape(ps) do
    req = for p <- ps["requireds"] || [], do: p["name"]
    %{req: req, plain?: Enum.all?(req, &is_binary/1) and Enum.all?(~w(optionals keywords posts), &(ps[&1] in [nil, []]))}
  end

  defp value(%{"type" => t} = v, _given) when t in @literals, do: v
  defp value(%{"type" => t, "elements" => []} = v, _given) when t in ["array_node", "hash_node"], do: v
  defp value(%{"type" => "local_variable_read_node", "name" => n}, given), do: given[n]
  defp value(_, _), do: nil

  # the constructor that a `super` reaches
  defp target(%{"type" => "call_node", "name" => n}, args, info, classes, seen) do
    d = info.methods[n]
    if d != nil and n not in seen, do: writes(d, args, info, classes, [n | seen])
  end

  defp target(_super, args, info, classes, _seen), do: up(info.sup, args, classes)

  # (Object's takes nothing and does nothing; another builtin class's is the
  # runtime's, also when the program adds methods to that class)
  defp up(name, args, classes) do
    case classes[name] do
      %{methods: %{"initialize" => d}} = info -> writes(d, args, info, classes, [])
      _ when name == "Object" -> if args in [[], :rest], do: {:ok, [], true}
      nil -> nil
      info -> if not RuBEAM.Values.builtin?(name), do: up(info.sup, args, classes)
    end
  end

  # What a statement that's a `super` passes on: a list of plain values, :rest
  # for all that the method was given; nil when it's anything else
  defp super_args(%{"block" => %{"type" => "block_node"}}, _, _), do: nil

  defp super_args(%{"type" => "forwarding_super_node"}, params, rest) do
    cond do
      not params.plain? -> nil
      rest == [] -> Enum.map(params.req, &read/1)
      params.req == [] -> :rest
      true -> nil
    end
  end

  defp super_args(%{"type" => "super_node", "arguments" => args} = n, params, rest),
    do: if(n["__super_name"] in [nil, "initialize"], do: passed(args, params, rest))

  defp super_args(%{"type" => "call_node", "receiver" => nil, "name" => "__super_initialize" <> _, "arguments" => args}, params, rest),
    do: passed(args, params, rest)

  defp super_args(_, _, _), do: nil

  defp passed(nil, _, _), do: []

  defp passed(%{"arguments" => args}, params, rest) do
    cond do
      Enum.all?(args, &plain?(&1, params.req)) -> args
      params.req == [] and rest != [] and Enum.sort(Enum.flat_map(args, &forwards/1)) == Enum.sort(rest) -> :rest
      true -> nil
    end
  end

  defp plain?(%{"type" => "local_variable_read_node", "name" => n}, req), do: n in req
  defp plain?(v, _), do: value(v, %{}) != nil

  # `*rest`, `**kw` of the method's own
  defp forwards(%{"type" => "splat_node", "expression" => %{"type" => "local_variable_read_node", "name" => n}}), do: [n]
  defp forwards(%{"type" => "assoc_splat_node", "value" => %{"type" => "local_variable_read_node", "name" => n}}), do: [n]
  defp forwards(%{"type" => t, "elements" => els}) when t in ["keyword_hash_node", "hash_node"], do: Enum.flat_map(els, &forwards/1)
  defp forwards(_), do: [nil]

  defp read(n), do: %{"type" => "local_variable_read_node", "name" => n, "line" => nil}

  defp rest_names(nil), do: []
  defp rest_names(ps), do: for(k <- ["rest", "keyword_rest"], %{"name" => n} <- [ps[k]], do: n)

  defp uses?(%{"type" => t}, _names) when t in ["forwarding_super_node", "super_node"], do: true
  defp uses?(%{"type" => "local_variable" <> _, "name" => n} = v, names), do: n in names or uses?(v["value"], names)
  defp uses?(%{} = n, names), do: Enum.any?(Map.values(n), &uses?(&1, names))
  defp uses?(l, names) when is_list(l), do: Enum.any?(l, &uses?(&1, names))
  defp uses?(_, _), do: false

  # `self.view_runtime = nil`, where every class the object may be of has it as
  # a plain writer (attr_internal): the assignment
  defp setter(%{"type" => "call_node", "receiver" => %{"type" => "self_node"}, "name" => n, "arguments" => %{"arguments" => [v]}, "block" => nil} = st, info, classes, subs) do
    ivar = if String.ends_with?(n, "=") and value(v, %{}) != nil, do: written(info, n, classes)

    if ivar && Enum.all?(subs[info.name] || [], &(written(classes[&1], n, classes) == ivar)),
      do: %{"type" => "instance_variable_write_node", "name" => ivar, "value" => v, "line" => st["line"]},
      else: st
  end

  defp setter(st, _, _, _), do: st

  # the instance variable that the class's writer `n` sets, if that's all it does
  defp written(info, n, classes) do
    attr = String.trim_trailing(n, "=")

    cond do
      d = info.methods[n] -> writer(d)
      {attr, :accessor} in info.attrs -> "@" <> attr
      up = classes[info.sup] -> written(up, n, classes)
      true -> nil
    end
  end

  defp writer(%{"parameters" => %{"requireds" => [%{"name" => p}]} = ps, "body" => %{"type" => "statements_node", "body" => [%{"type" => "instance_variable_write_node", "name" => iv, "value" => %{"type" => "local_variable_read_node", "name" => p}}]}}),
    do: if(shape(ps).plain? and rest_names(ps) == [], do: iv)

  defp writer(_), do: nil
end
