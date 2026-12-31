defmodule RuBEAM.Native.Response do
  @moduledoc """
  The parts of ActionDispatch::Response that are the same for nearly every response
  (`shims/patches/action_dispatch/http/response.after.rb`): one is made as a copy of an
  empty one, and what a commit has to look at is seen in one pass over the headers.
  """
  require RuBEAM.PD, as: PD
  alias RuBEAM.{Holder, Obj, Values}

  # (the parts of a response that are its own)
  @own [:"@stream", :"@request"]

  @doc "an empty response's state, for `like/1`"
  def blank(%Obj{ivars: %{__holder__: id}} = o) when is_integer(id), do: {:rubeam_blank, %{o | ivars: nil}, Map.drop(PD.get(id), @own)}

  @doc "a new response in that state"
  def like({:rubeam_blank, o, state}), do: %{o | ivars: Holder.new(state)}

  @doc "sets a header (its name in lower case) that the response doesn't have yet; false when it does"
  def add(%Obj{ivars: %{__holder__: id}}, name, value) when is_binary(value) do
    with %{:"@headers" => headers} = state <- PD.get(id), %Obj{} = headers <- added(headers, name, value) do
      PD.put(id, %{state | :"@headers" => headers})
      true
    else
      _ -> false
    end
  end

  def add(_, _, _), do: false

  @doc """
  Gives a response without a content type this one, as `keep_type` kept it: the header and
  its parts. False when it wasn't kept, or the response has one.
  """
  def type(%Obj{ivars: %{__holder__: id}}, type, charset) do
    with {header, parsed} <- :persistent_term.get({__MODULE__, :type, type, charset}, nil),
         %{:"@headers" => headers} = state <- PD.get(id),
         %Obj{} = headers <- added(headers, "content-type", header) do
      PD.put(id, Map.merge(state, %{:"@headers" => headers, :"@parsed_content_type_raw" => header, :"@parsed_content_type" => parsed}))
      true
    else
      _ -> false
    end
  end

  def keep_type(type, charset, header, parsed) do
    RuBEAM.Once.put({__MODULE__, :type, type, charset}, {header, parsed})
    nil
  end

  defp added(%Obj{class: "Rack::Headers", ivars: %{__value__: {:hash, pairs}} = iv} = headers, name, value) do
    if not List.keymember?(pairs, name, 0), do: %{headers | ivars: %{iv | __value__: Values.mh({:hash, pairs ++ [{name, value}]})}}
  end

  defp added(%Obj{class: "Rack::Headers", ivars: %{__value__: {:mhash, m, rev} = h} = iv} = headers, name, value) when is_list(rev) do
    if not is_map_key(m, name), do: %{headers | ivars: %{iv | __value__: Values.mh_put(h, name, value)}}
  end

  defp added(_, _, _), do: nil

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
