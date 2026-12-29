defmodule RuBEAM.Native.Redis do
  @moduledoc "Redis' protocol, for shims/patches/redis_client."

  @doc "`buffer` and the command after it, or :fallback when it holds more than Strings, Symbols and Integers"
  def dump(command, buffer) when is_list(command), do: args(command, <<buffer::binary, ?*, Integer.to_string(length(command))::binary, "\r\n">>)
  def dump(_, _), do: {:sym, "fallback"}

  defp args([], out), do: out
  defp args([s | rest], out) when is_binary(s), do: args(rest, <<out::binary, ?$, Integer.to_string(byte_size(s))::binary, "\r\n", s::binary, "\r\n">>)
  defp args([{:sym, s} | rest], out), do: args([s | rest], out)
  defp args([i | rest], out) when is_integer(i), do: args([Integer.to_string(i) | rest], out)
  defp args(_, _), do: {:sym, "fallback"}
end
