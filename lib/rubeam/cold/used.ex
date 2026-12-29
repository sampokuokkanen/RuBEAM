defmodule RuBEAM.Cold.Used do
  @moduledoc """
  The methods of Rails and the gems that programs are known to call: used.txt, written
  by bench/used.sh. (A module of its own: only a compile needs it.)
  """
  @file_name Path.join(__DIR__, "used.txt")
  @external_resource @file_name
  @text File.read!(@file_name)
  def text, do: @text
end
