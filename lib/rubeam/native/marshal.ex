defmodule RuBEAM.Native.Marshal do
  @moduledoc """
  Marshal on the BEAM: a value is a term, so it dumps as the external term
  format (behind a tag, so other bytes fail to load as in Ruby). Round trips
  within RuBEAM; not CRuby's Marshal format.
  """

  alias RuBEAM.RubyError

  @tag "\x04\x08CRM"

  def dump(v), do: @tag <> :erlang.term_to_binary(RuBEAM.Holder.pack(v))

  def load(@tag <> bin) do
    RuBEAM.Holder.unpack(:erlang.binary_to_term(bin))
  rescue
    ArgumentError -> RubyError.raise!("ArgumentError", "marshal data too short")
  end

  def load(s) when is_binary(s), do: RubyError.raise!("TypeError", "incompatible marshal file format (can't be read)")
  def load(_), do: RubyError.raise!("TypeError", "instance of IO needed")
end
