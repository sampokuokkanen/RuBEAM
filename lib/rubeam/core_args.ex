defmodule RuBEAM.CoreArgs do
  @moduledoc """
  A core method called with arguments none of its clauses takes: what Ruby does.

  `core_args.txt` is what CRuby answered when each method was called with too
  many arguments, too few, and an object of the wrong class in each place
  (`tool/core_args.rb`): how many it takes, and the error it raises, by place.
  It's read only when a call has matched nothing, so calls that work pay nothing.

  In order: the wrong number of arguments; an argument that converts (`to_str`,
  `to_int`, `to_ary`, `to_hash`, a Float where an Integer goes), and the call
  again; an argument of the wrong class. What's left is a call Ruby takes and
  RuBEAM doesn't yet, which says so.
  """
  alias RuBEAM.{Builtins, Obj, RubyError, Values}
  alias RuBEAM.Interpreter, as: I

  @file_path Path.join(__DIR__, "core_args.txt")
  @external_resource @file_path

  @table (for line <- String.split(File.read!(@file_path), "\n", trim: true), into: %{} do
            [class, name, takes | errors] = String.split(line, "\t")

            {min, max} =
              case String.split(takes, "..") do
                [a, b] -> {String.to_integer(a), String.to_integer(b)}
                ["*"] -> {0, nil}
                [a] -> if String.ends_with?(a, "+"), do: {String.to_integer(String.trim_trailing(a, "+")), nil}, else: {String.to_integer(a), String.to_integer(a)}
              end

            error = fn
              "-" -> nil
              # (the classes the place takes)
              <<c, _::binary>> = e when c in ?A..?Z -> if String.contains?(e, ":"), do: e |> String.split(":", parts: 2) |> List.to_tuple(), else: String.split(e, ",")
              "" -> []
            end

            {{class, name}, {takes, min, max, errors |> Enum.map(error) |> Enum.chunk_every(3) |> Enum.map(&List.to_tuple/1)}}
          end)

  @doc "For a call no clause takes: its value with the arguments converted (`again`: the call to make), or the error"
  def unmatched(r, name, args, env, again) do
    judge(r, name, args, env, again, fn known? ->
      if known? or RuBEAM.MethodTables.responds?(Values.class_of(r), name) == true, do: missing(r, name, args), else: undefined(r, name)
    end)
  end

  @doc "The same for a call that failed inside with an Elixir error: that error, when the arguments aren't the reason"
  def crashed(r, name, args, env, e, stack, again),
    do: judge(r, name, args, env, again, fn _ -> :erlang.raise(:error, e, stack) end)

  # `otherwise`: what to do when nothing is wrong with the arguments (given
  # whether the method is in the table)
  defp judge(r, name, args, env, again, otherwise) do
    class = Values.class_of(r)
    plain = plain(args)

    case @table do
      _ when plain !== args ->
        again.(plain)

      %{{^class, ^name} => {takes, min, max, errors}} ->
        n = length(args)
        # (keywords arrive as a trailing Hash, which the count doesn't include)
        kw? = match?({:hash, [{{:sym, _}, _} | _]}, List.last(args))
        if n < min or (max != nil and n > max and not (kw? and n == max + 1)), do: wrong_number(n, takes)
        errors = for_all(errors, max, n)
        converted = convert(args, errors, env)

        # (!==: 1.0 becoming 1 is a change)
        if converted !== args do
          again.(converted)
        else
          check_all(args, errors, kw?)
          otherwise.(true)
        end

      _ ->
        otherwise.(false)
    end
  end

  @doc "Strings of a class that extends String (a SafeBuffer), as a core method reads them: their text"
  def plain(args), do: Enum.map(args, &plain1/1)
  defp plain1(%Obj{ivars: %{__value__: s}}) when is_binary(s), do: s
  defp plain1(x), do: x

  # (of the errors a method with *args has, the last goes for the rest)
  defp for_all([_ | _] = errors, nil, n), do: errors ++ List.duplicate(List.last(errors), max(0, n - length(errors)))
  defp for_all(errors, _, _), do: errors

  @doc "The arguments of a call that changes its receiver, converted, when that makes others of them; or nil"
  def converted(r, name, args, env) do
    with {_, _, max, errors} <- Map.get(@table, {Values.class_of(r), name}) do
      new = convert(args, for_all(errors, max, length(args)), env)
      if new !== args, do: new
    end
  end

  @doc "x as a String, for a method that checks its own argument"
  def str(x, _env) when is_binary(x), do: x

  def str(x, env) do
    case convert_to(x, "String", env) do
      s when is_binary(s) -> s
      nil -> RubyError.raise!("TypeError", "no implicit conversion of nil into String")
      other -> RubyError.raise!("TypeError", "no implicit conversion of #{shown(other)} into String")
    end
  end

  @doc "x as an Integer, for a method that checks its own argument"
  def int(x, _env) when is_integer(x), do: x

  def int(x, env) do
    case convert_to(x, "Integer", env) do
      i when is_integer(i) -> i
      nil -> RubyError.raise!("TypeError", "no implicit conversion of nil into Integer")
      other -> RubyError.raise!("TypeError", "no implicit conversion of #{shown(other)} into Integer")
    end
  end

  @doc "`Array.try_convert(x)`: x, what its to_ary answers, or nil"
  def try_convert(x, want, env) do
    cond do
      is?(x, want) -> x
      not is_struct(x, Obj) -> nil
      true -> if((v = convert_to(x, want, env, true)) === x, do: nil, else: v)
    end
  end

  def undefined(r, name), do: RubyError.raise!("NoMethodError", Values.no_method(r, name))

  # (not "yet": there won't be one)
  defp missing(r, "binding", _), do: undefined(r, "binding")

  # (called here without a variable to put the change in: by a Symbol's proc, a Method object)
  defp missing(r, name, args) do
    if String.ends_with?(name, "!") and RuBEAM.MethodTables.core_bang?(name) do
      RubyError.raise!("ImmutableError", "#{name} changes the #{Values.class_of(r)} it's called on, which is a copy here: " <>
        "for the elements of an array use map (`map(&:#{String.trim_trailing(name, "!")})`) or map!, else call it on the variable")
    end

    given = if args == [], do: "", else: " with (#{Enum.map_join(args, ", ", &Values.class_of/1)})"
    RubyError.raise!("NoMethodError", "undefined method '#{name}' for #{Values.describe(r)}: RuBEAM doesn't have #{Values.class_of(r)}##{name}#{given} yet")
  end

  defp wrong_number(n, takes), do: RubyError.raise!("ArgumentError", "wrong number of arguments (given #{n}, expected #{takes})")

  defp convert(args, errors, env) do
    args
    |> Enum.with_index()
    |> Enum.map(fn {a, i} ->
      case Enum.at(errors, i) do
        {{_, msg}, _, takes} -> if Values.class_of(a) in takes and not is_float(a), do: a, else: convert_to(a, wanted(msg), env)
        _ -> a
      end
    end)
  end

  defp wanted(msg) do
    Enum.find(~w(Integer String Array Hash), &String.ends_with?(msg, "conversion of %s into #{&1}")) || if(String.ends_with?(msg, "(expected Regexp)"), do: "String")
  end

  # (nil_too: an answer of nil is one too)
  defp convert_to(a, want, env, nil_too \\ false)
  defp convert_to(f, "Integer", _env, _) when is_float(f), do: trunc(f)

  defp convert_to(%Obj{} = o, want, env, nil_too) when want != nil do
    m = %{"Integer" => "to_int", "String" => "to_str", "Array" => "to_ary", "Hash" => "to_hash"}[want]

    if I.call(o, "respond_to?", [{:sym, m}, true], nil, nil, env) == true do
      # (a Hash subclass's to_hash is the object itself: the core method gets its hash)
      v =
        case I.call(o, m, [], nil, nil, env) do
          %Obj{ivars: %{__value__: h}} when want == "Hash" -> h
          v -> v
        end

      if is?(v, want) or (nil_too and v == nil),
        do: v,
        else: RubyError.raise!("TypeError", "can't convert #{shown(o)} into #{want} (#{shown(o)}##{m} gives #{shown(v)})")
    else
      o
    end
  end

  defp convert_to(a, _, _, _), do: a

  defp is?(v, "Integer"), do: is_integer(v)
  defp is?(v, "String"), do: is_binary(v) or match?(%Obj{ivars: %{__value__: s}} when is_binary(s), v)
  defp is?(v, "Array"), do: is_list(v) or match?(%Obj{ivars: %{__value__: s}} when is_list(s), v)
  defp is?({t, _}, "Hash") when t == :hash, do: true
  defp is?({:dhash, _, _}, "Hash"), do: true
  defp is?({:mhash, _, _}, "Hash"), do: true
  defp is?(_, _), do: false

  defp check_all(args, errors, kw?) do
    # (keywords, as a trailing Hash, are no argument of that place)
    if(kw?, do: Enum.drop(args, -1), else: args) |> Enum.zip(errors) |> Enum.each(fn {a, e} -> check(a, e) end)
  end

  # raises when the argument is of a class the method's place for it refuses
  defp check(nil, {_, {class, msg}, _}), do: RubyError.raise!(class, msg)

  defp check(a, {{class, msg}, _, takes}) do
    if Values.shown_class(Values.class_of(a)) not in takes and not value?(a, takes),
      do: RubyError.raise!(class, String.replace(msg, "%s", if(String.contains?(msg, "comparison of"), do: Builtins.compared(a, nil), else: shown(a))))
  end

  defp check(_, _), do: :ok

  # (an object of a subclass of String, Array or Hash)
  defp value?(%Obj{ivars: %{__value__: v}}, takes), do: Values.class_of(v) in takes
  defp value?(a, takes), do: a in [:infinity, :neg_infinity, :nan] and "Float" in takes

  defp shown(nil), do: "nil"
  defp shown(b) when is_boolean(b), do: to_string(b)
  defp shown(v), do: Values.shown_class(Values.class_of(v))

end
