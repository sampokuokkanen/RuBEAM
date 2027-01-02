defmodule RuBEAM.Native.Tap do
  @moduledoc "What `x.tap { |a, b| … }` is compiled with (RuBEAM.Tap)."
  alias RuBEAM.{Interpreter, Obj}

  @doc "has the object's class a `tap` of its own?"
  def own?(env, %Obj{} = x), do: Interpreter.user_method(x, "tap", env.program, false) != nil
  def own?(_, _), do: false

  @doc """
  `x` with what the block left in its parameters, `shape` a list where they are `(a, b)`. What isn't an Array is the
  first parameter itself; an object with a `to_ary` of its own stays as it is.
  """
  def back(x, left, shape) when is_list(x), do: put(x, left, shape)
  def back(%Obj{ivars: %{__value__: l} = iv} = x, left, shape) when is_list(l), do: %{x | ivars: %{iv | __value__: put(l, left, shape)}}
  def back(%Obj{class: c}, [%Obj{class: c} = first | _], [nil | _]), do: first
  def back(%Obj{} = x, _, _), do: x
  def back(x, [first | _], [shape | _]), do: if(is_list(shape), do: back(x, first, shape), else: first)
  def back(x, _, _), do: x

  defp put([x | rest], [new | left], [nil | shape]) when x === new, do: [x | put(rest, left, shape)]
  defp put([_ | rest], [new | left], [nil | shape]), do: [new | put(rest, left, shape)]
  defp put([x | rest], [new | left], [inner | shape]), do: [back(x, new, inner) | put(rest, left, shape)]
  defp put(rest, _, _), do: rest

  def same?(a, b), do: a === b
end
