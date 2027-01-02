defmodule RuBEAM.Native.Tap do
  @moduledoc "What `x.tap { |a, b| … }` is compiled with (RuBEAM.Tap)."
  alias RuBEAM.{Interpreter, Obj}

  @doc "has the object's class a `tap` of its own?"
  def own?(env, x), do: own?(env, x, "tap")

  defp own?(env, x, name) when is_struct(x, Obj) or (is_tuple(x) and elem(x, 0) == :class), do: Interpreter.user_method(x, name, env.program, false) != nil
  defp own?(_, _, _), do: false

  @doc """
  `x` with what the block left in its parameters, `shape` a list where they are `(a, b)`. What isn't an Array is the
  first parameter itself; an object with a `to_ary` of its own stays as it is.
  """
  def back(env, x, left, shape), do: put_in(x, left, shape, env)

  defp put_in(x, left, shape, env) when is_list(x), do: put(x, left, shape, env)
  defp put_in(%Obj{ivars: %{__value__: l} = iv} = x, left, shape, env) when is_list(l), do: %{x | ivars: %{iv | __value__: put(l, left, shape, env)}}
  defp put_in(x, [first | _], [inner | _], env) when is_list(inner), do: put_in(x, first, inner, env)
  defp put_in(x, [first | _], _, env), do: if(alike?(x, first) and not own?(env, x, "to_ary"), do: first, else: x)
  defp put_in(x, _, _, _), do: x

  # (an Enumerator's block is given its elements)
  defp alike?(%Obj{class: c}, %Obj{class: c}), do: true
  defp alike?(%Obj{}, _), do: false
  defp alike?(x, y) when is_tuple(x) and is_tuple(y), do: RuBEAM.Values.class_of(x) == RuBEAM.Values.class_of(y)
  defp alike?(x, y), do: is_binary(x) and is_binary(y)

  defp put([x | rest], [new | left], [nil | shape], env), do: [if(x === new, do: x, else: new) | put(rest, left, shape, env)]
  defp put([x | rest], [new | left], [inner | shape], env), do: [put_in(x, new, inner, env) | put(rest, left, shape, env)]
  defp put(rest, _, _, _), do: rest

  def same?(a, b), do: a === b
  def merged?(a, b), do: is_struct(a, Obj) and a === b
end
