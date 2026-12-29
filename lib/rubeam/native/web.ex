defmodule RuBEAM.Native.Web do
  @moduledoc """
  Native helpers for the web stdlib shims (`shims/uri.rb`, Rack's hot paths):
  percent-encoding as Ruby's URI does it.
  """

  @doc "URI.encode_www_form_component: unreserved *-._ and alnum kept, space -> +"
  # SecureRandom
  def random_bytes(n) when is_integer(n) and n >= 0, do: :crypto.strong_rand_bytes(n)
  def hex_encode(bin) when is_binary(bin), do: Base.encode16(bin, case: :lower)
  def base64(bin) when is_binary(bin), do: Base.encode64(bin)

  @doc "A random UUID (version 4)"
  def uuid do
    <<a::48, _::4, b::12, _::2, c::62>> = :crypto.strong_rand_bytes(16)
    <<p::binary-8, q::binary-4, r::binary-4, s::binary-4, t::binary-12>> = Base.encode16(<<a::48, 4::4, b::12, 2::2, c::62>>, case: :lower)
    <<p::binary, ?-, q::binary, ?-, r::binary, ?-, s::binary, ?-, t::binary>>
  end
  def bytes_to_int(bin) when is_binary(bin), do: :binary.decode_unsigned(bin)

  def encode_www_form_component(s) when is_binary(s) do
    for <<c <- s>>, into: "" do
      cond do
        c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?*, ?-, ?., ?_] -> <<c>>
        c == ?\s -> "+"
        true -> "%" <> hex(c)
      end
    end
  end

  @doc "URI.decode_www_form_component: + -> space, %XX -> byte; a bad escape raises"
  def decode_www_form_component(s) when is_binary(s) do
    if Regex.match?(~r/%(?![0-9a-fA-F]{2})/, s),
      do: RuBEAM.RubyError.raise!("ArgumentError", "invalid %-encoding (#{s})"),
      else: unescape(String.replace(s, "+", " "))
  end

  @doc "RFC 2396 escape: everything but unreserved and reserved characters"
  def escape(s) when is_binary(s) do
    for <<c <- s>>, into: "" do
      if c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in ~c"-_.!~*'();/?:@&=+$,[]",
        do: <<c>>,
        else: "%" <> hex(c)
    end
  end

  @doc "%XX -> byte (invalid sequences are left alone)"
  def unescape(s) when is_binary(s), do: unescape(s, [])

  defp unescape(<<"%", a, b, rest::binary>>, acc) when (a in ?0..?9 or a in ?a..?f or a in ?A..?F) and (b in ?0..?9 or b in ?a..?f or b in ?A..?F),
    do: unescape(rest, [acc, String.to_integer(<<a, b>>, 16)])

  defp unescape(<<c, rest::binary>>, acc), do: unescape(rest, [acc, c])
  defp unescape(<<>>, acc), do: IO.iodata_to_binary(acc)

  defp hex(c), do: c |> Integer.to_string(16) |> String.pad_leading(2, "0")

  @doc """
  RFC 3986-ish split of a URI reference ->
  [scheme, userinfo, host, port, path, query, fragment] (nil for absent parts)
  """
  def split(s) do
    re = ~r{\A(?:([A-Za-z][A-Za-z0-9+\-.]*):)?(?://(?:([^@/?#]*)@)?(\[[^\]]*\]|[^:/?#]*)(?::(\d*))?)?([^?#]*)(?:\?([^#]*))?(?:#(.*))?\z}s

    case Regex.run(re, s) do
      nil ->
        nil

      [_ | parts] ->
        parts = parts ++ List.duplicate("", 7 - length(parts))
        [scheme, userinfo, host, port, path, query, fragment] = parts
        authority? = String.contains?(s, "//") and Regex.match?(~r{\A(?:[A-Za-z][A-Za-z0-9+\-.]*:)?//}, s)
        query? = String.contains?(s, "?")
        fragment? = String.contains?(s, "#")

        [
          blank(scheme),
          blank(userinfo),
          if(authority?, do: host, else: nil),
          if(port == "", do: nil, else: String.to_integer(port)),
          path,
          if(query?, do: query, else: nil),
          if(fragment?, do: fragment, else: nil)
        ]
    end
  end

  defp blank(""), do: nil
  defp blank(s), do: s
end
