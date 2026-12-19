defmodule Corundum.PD do
  @moduledoc """
  The process dictionary, as `Process.get/put/delete` answer (nil for no
  value), expanded in place: those are functions that call one another before
  the VM's (`Process.get/1` is two calls on top of `:erlang.get/1`), and the
  runtime reads the dictionary about a thousand times per query (holders, the
  method cache's copy, shared maps). No value stored is `:undefined`.
  """

  defmacro get(key, default \\ nil) do
    quote do
      case :erlang.get(unquote(key)) do
        :undefined -> unquote(default)
        v -> v
      end
    end
  end

  defmacro put(key, value) do
    quote do
      case :erlang.put(unquote(key), unquote(value)) do
        :undefined -> nil
        old -> old
      end
    end
  end

  defmacro delete(key) do
    quote do
      case :erlang.erase(unquote(key)) do
        :undefined -> nil
        old -> old
      end
    end
  end
end
