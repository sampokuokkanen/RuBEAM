defmodule RuBEAM.Native.Response do
  @moduledoc """
  The parts of ActionDispatch::Response that are the same for nearly every response
  (`shims/patches/action_dispatch/http/response.after.rb`): one is made as a copy of an
  empty one, and what a commit has to look at is seen in one pass over the headers.
  """
  require RuBEAM.PD, as: PD
  alias RuBEAM.{Holder, Obj}

  # (the parts of a response that are its own)
  @own [:"@stream", :"@request"]

  @doc "an empty response's state, for `like/1`"
  def blank(%Obj{ivars: %{__holder__: id}} = o) when is_integer(id), do: {:rubeam_blank, %{o | ivars: nil}, Map.drop(PD.get(id), @own)}

  @doc "a new response in that state"
  def like({:rubeam_blank, o, state}), do: %{o | ivars: Holder.new(state)}

  @doc """
  Whether a response is as it should be sent: it has a content type, nothing about
  caching, and a status that comes with a body. (Any other is left to Rails.)
  """
  def settled(%Obj{ivars: %{__value__: {:hash, pairs}}}, status) when is_list(pairs) and is_integer(status) and status >= 200 and status not in [204, 205, 304],
    do: settled(pairs, false)

  def settled([{"content-type", <<c, _::binary>>} | rest], _) when c not in [?;, ?\s, ?\t, ?\r, ?\n, ?\v, ?\f], do: settled(rest, true)
  def settled([{k, _} | _], _) when k in ["content-type", "cache-control", "etag", "last-modified"], do: false
  def settled([_ | rest], typed), do: settled(rest, typed)
  def settled([], typed), do: typed
  def settled(_, _), do: false
end
