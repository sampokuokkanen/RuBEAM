defmodule RuBEAM.Native.Tap do
  @moduledoc """
  `list.tap { |a, b| … }` (RuBEAM.Desugar): the list, with what the block left in its parameters. Anything but an
  Array is the first parameter itself.
  """
  def back(list, left) when is_list(list), do: put(list, left)
  def back(_, [x | _]), do: x

  defp put([_ | rest], [x | left]), do: [x | put(rest, left)]
  defp put(rest, _), do: rest
end
