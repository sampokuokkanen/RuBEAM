defmodule RuBEAM.Sent do
  @moduledoc """
  `record.send(:hook_state)`, a name that's written out, as the call it stands for: 40 ns for 500. It's also an end to
  taking every method with a `send` in it for one that changes its object, as a name that isn't known might.

  The call is marked `__sent`: the compiler leaves out the check that turns a private method away (`hidden_names`).
  Left as they are: `public_send`, which has to turn them away; a name that Kernel or Module has as a function
  (`send(:puts)`, `send(:define_method, …)`), or that's a method at the top of a file, of `class Object` or of a module
  included there, which classes have too; a writer's (`send(:x=, 1)` gives what the method does, `x = 1` gives 1); one
  whose arguments or block have the name in them again; and everything, where a class has a `send` of its own: a def,
  an alias, or a macro given the name.
  """
  @own ~w(__callee__ __dir__ __method__ abort alias_method append_features at_exit attr attr_accessor attr_reader attr_writer autoload
          autoload_relative binding block_given? caller caller_locations catch class class_eval class_exec const_added const_missing
          const_get const_set define_method define_singleton_method eval exec exit extend extend_object extended fail fork format gem gets
          global_variables include included inherited initialize initialize_clone initialize_copy initialize_dup instance_eval
          instance_exec instance_variable_get instance_variable_set iterator? lambda load local_variables loop method_added
          method_missing method_removed method_undefined module_eval module_exec module_function open p pp prepend
          prepend_features prepended print printf private private_class_method private_constant proc protected public
          public_class_method public_constant public_send putc puts raise rand readline readlines refine remove_const
          remove_instance_variable remove_method require require_relative respond_to_missing? ruby2_keywords select send
          set_trace_func singleton_method_added singleton_method_removed singleton_method_undefined sleep spawn sprintf srand
          syscall system test throw trace_var trap undef_method untrace_var using warn)

  @doc "`own?` of the program as it was written: a macro's or an `alias`'s `send` is no longer told by its name here"
  def run(ast, own?) do
    left = MapSet.union(MapSet.new(@own), top_defs(ast["statements"], MapSet.new()))
    # (and of the modules that Object includes)
    left = case shared(ast["statements"], []) do
      [] -> left
      names -> module_defs(ast["statements"], names, left)
    end

    own? = own? or own?(ast)
    Process.put(__MODULE__, own?)
    if own?, do: ast, else: walk(ast, left)
  end

  @doc "was there one, in the program last run through here?"
  def found_own?, do: Process.get(__MODULE__, false)

  @doc "has a class of the program a `send` of its own?"
  def own?(ast), do: own_send?(ast["statements"])

  defp walk(%{"type" => "call_node", "name" => s, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => m} | rest]} = args} = n, left)
       when s in ["send", "__send__"] and is_binary(m) do
    # (one that has the name in it again, `x.send(:name, y.name)`, would turn away no call of a private method there)
    if Regex.match?(~r/\A[a-z_]\w*[?!]?\z/, m) and not MapSet.member?(left, m) and not match?("__tl_" <> _, m) and
         not has?([n["receiver"], rest, n["block"]], m) do
      each(%{n | "name" => m, "arguments" => if(rest == [], do: nil, else: %{args | "arguments" => rest}),
             "receiver" => n["receiver"] || %{"type" => "self_node", "line" => n["line"]}} |> Map.put("__sent", true), left)
    else
      each(n, left)
    end
  end

  defp walk(%{} = n, left) when not is_struct(n), do: each(n, left)
  defp walk(l, left) when is_list(l), do: Enum.map(l, &walk(&1, left))
  defp walk(x, _), do: x

  defp each(n, left), do: Map.new(n, fn {k, v} -> {k, walk(v, left)} end)

  # (in an `if` at the top too)
  @everybodys ~w(Object Kernel BasicObject Module Class)
  defp top_defs(%{"type" => t, "constant_path" => %{"name" => n}, "body" => b}, acc) when t in ["class_node", "module_node"] and n in @everybodys,
    do: top_defs(b, acc)

  defp top_defs(%{"type" => "def_node", "name" => m}, acc), do: MapSet.put(acc, m)
  defp top_defs(%{"type" => t}, acc) when t in ["class_node", "module_node", "singleton_class_node"], do: acc
  defp top_defs(%{} = n, acc) when not is_struct(n), do: Enum.reduce(n, acc, fn {_, v}, acc -> top_defs(v, acc) end)
  defp top_defs(l, acc) when is_list(l), do: Enum.reduce(l, acc, &top_defs/2)
  defp top_defs(_, acc), do: acc

  # the names of the modules included in Object: by `include X` at the top or in `class Object`, and by `Object.include(X)`
  defp shared(%{"type" => t, "constant_path" => %{"name" => n}, "body" => b}, acc) when t in ["class_node", "module_node"] and n in @everybodys,
    do: shared(b, acc)

  defp shared(%{"type" => t} = n, acc) when t in ["class_node", "module_node", "singleton_class_node", "def_node"], do: objects(n["body"], acc)
  defp shared(%{"type" => "call_node", "name" => "include", "receiver" => nil, "arguments" => args}, acc), do: constants(args, acc)
  defp shared(%{"type" => "call_node"} = n, acc), do: Enum.reduce(n, objects(n, acc), fn {_, v}, acc -> shared(v, acc) end)
  defp shared(%{} = n, acc) when not is_struct(n), do: Enum.reduce(n, acc, fn {_, v}, acc -> shared(v, acc) end)
  defp shared(l, acc) when is_list(l), do: Enum.reduce(l, acc, &shared/2)
  defp shared(_, acc), do: acc

  # `Object.include(X)`, `Object.send(:include, X)`, wherever it is
  defp objects(%{"type" => "call_node", "name" => m, "receiver" => %{"name" => n}, "arguments" => args}, acc) when n in @everybodys and m in ["include", "send", "prepend"],
    do: constants(args, acc)

  defp objects(%{} = n, acc) when not is_struct(n), do: Enum.reduce(n, acc, fn {_, v}, acc -> objects(v, acc) end)
  defp objects(l, acc) when is_list(l), do: Enum.reduce(l, acc, &objects/2)
  defp objects(_, acc), do: acc

  defp constants(%{"arguments" => l}, acc), do: for(%{"type" => t, "name" => n} when t in ["constant_read_node", "constant_path_node"] <- l, do: n) ++ acc
  defp constants(_, acc), do: acc

  defp module_defs(%{"type" => "module_node", "constant_path" => %{"name" => n}, "body" => b}, names, acc),
    do: if(n in names, do: defs(b, acc), else: module_defs(b, names, acc))

  defp module_defs(%{} = n, names, acc) when not is_struct(n), do: Enum.reduce(n, acc, fn {_, v}, acc -> module_defs(v, names, acc) end)
  defp module_defs(l, names, acc) when is_list(l), do: Enum.reduce(l, acc, &module_defs(&1, names, &2))
  defp module_defs(_, _, acc), do: acc

  defp defs(%{"type" => "def_node", "name" => m}, acc), do: MapSet.put(acc, m)
  defp defs(%{} = n, acc) when not is_struct(n), do: Enum.reduce(n, acc, fn {_, v}, acc -> defs(v, acc) end)
  defp defs(l, acc) when is_list(l), do: Enum.reduce(l, acc, &defs/2)
  defp defs(_, acc), do: acc

  # (`alias send x`, `alias_method :send, …`, `define_method(:send)`, `def_delegator :@io, :send`, `a_macro_of_its_own :send`)
  @asks ~w(respond_to? method instance_method public_method send public_send __send__ method_defined? p puts)
  @names ~w(send __send__)
  defp own_send?(%{"type" => "def_node", "name" => name}) when name in @names, do: true
  defp own_send?(%{"type" => "alias_node", "new_name" => name} = n), do: names_send?(name) or own_send?(Map.values(n))
  # (the socket's own, in RuBEAM's shim: told apart as it runs. Names with `__rubeam_` are RuBEAM's)
  defp own_send?(%{"type" => "call_node", "name" => "alias_method", "arguments" => %{"arguments" => [_, %{"unescaped" => "__rubeam_socket_send"}]}}), do: false

  defp own_send?(%{"type" => "call_node", "name" => name, "receiver" => r, "arguments" => args} = n)
       when name not in @asks and (r == nil or name in ["alias_method", "define_method", "define_singleton_method"]),
       do: names_send?(args) or own_send?(Map.values(n))

  defp own_send?(%{} = n) when not is_struct(n), do: Enum.any?(n, fn {_, v} -> own_send?(v) end)
  defp own_send?(l) when is_list(l), do: Enum.any?(l, &own_send?/1)
  defp own_send?(_), do: false

  defp names_send?(name) when name in @names, do: true
  defp names_send?(%{"unescaped" => name}) when name in @names, do: true
  defp names_send?(%{"type" => t}) when t in ["block_node", "def_node", "call_node"], do: false
  defp names_send?(%{} = n) when not is_struct(n), do: Enum.any?(n, fn {_, v} -> names_send?(v) end)
  defp names_send?(l) when is_list(l), do: Enum.any?(l, &names_send?/1)
  defp names_send?(_), do: false

  defp has?(m, m), do: true
  defp has?(%{} = n, m) when not is_struct(n), do: Enum.any?(n, fn {_, v} -> has?(v, m) end)
  defp has?(l, m) when is_list(l), do: Enum.any?(l, &has?(&1, m))
  defp has?(_, _), do: false
end
