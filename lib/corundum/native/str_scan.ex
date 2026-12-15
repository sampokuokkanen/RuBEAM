defmodule Corundum.Native.StrScan do
  @moduledoc """
  Native half of the `strscan` shim (`shims/strscan.rb`). Positions are byte
  offsets, as in CRuby's StringScanner. A pattern is matched against the rest
  of the string (an O(1) sub-binary), so `\\A` and `^` anchor at the scan
  position.
  """
  alias Corundum.Regexp, as: Re

  @doc """
  Match `pat` (regexp or string) at/after byte `pos`.
  `anchored`: only at `pos` (scan/skip/match?/check) or anywhere after it
  (scan_until/skip_until/exist?/check_until).
  -> nil | [start, finish, groups] with byte offsets into the whole string and
  groups as [[start, len] | nil] (group 0 first)
  """
  def match(str, pos, pat, anchored) when is_binary(pat) do
    rest = binary_part(str, pos, byte_size(str) - pos)

    cond do
      anchored and String.starts_with?(rest, pat) ->
        [pos, pos + byte_size(pat), [[pos, byte_size(pat)]]]

      anchored ->
        nil

      true ->
        case :binary.match(rest, pat) do
          {i, l} -> [pos, pos + i + l, [[pos + i, l]]]
          :nomatch -> nil
        end
    end
  end

  def match(str, pos, {:regex, _, _} = re, anchored) do
    rest = binary_part(str, pos, byte_size(str) - pos)
    opts = if anchored, do: [:anchored, {:capture, :all, :index}], else: [{:capture, :all, :index}]

    case :re.run(rest, Re.compile(re), opts) do
      {:match, [{s, l} | _] = idxs} ->
        groups = Enum.map(idxs, fn {-1, 0} -> nil; {gs, gl} -> [pos + gs, gl] end)
        [pos, pos + s + l, groups]

      :nomatch ->
        nil
    end
  end

  def slice(str, start, len) do
    len = max(min(len, byte_size(str) - start), 0)
    if start > byte_size(str), do: nil, else: binary_part(str, start, len)
  end

  def bytesize(str), do: byte_size(str)

  @doc "next character at byte `pos` -> [char, byte_length] | nil"
  def getch(str, pos) when pos >= byte_size(str), do: nil

  def getch(str, pos) do
    rest = binary_part(str, pos, byte_size(str) - pos)

    case String.next_grapheme(rest) do
      {g, _} -> [g, byte_size(g)]
      nil -> nil
    end
  end

  @doc "characters before byte `pos` (`charpos`)"
  def charpos(str, pos), do: String.length(binary_part(str, 0, pos))

  def bol?(_str, 0), do: true
  def bol?(str, pos), do: :binary.at(str, pos - 1) == ?\n

  @doc "CRuby's inspect: up to 5 bytes either side of the position, bytes shown as such"
  def inspect(str, pos) do
    size = byte_size(str)

    if pos >= size do
      "#<StringScanner fin>"
    else
      before =
        cond do
          pos == 0 -> ""
          pos > 5 -> " " <> dump("..." <> binary_part(str, pos - 5, 5)) <> ""
          true -> " " <> dump(binary_part(str, 0, pos))
        end

      after_ = if size - pos > 5, do: binary_part(str, pos, 5) <> "...", else: binary_part(str, pos, size - pos)
      "#<StringScanner #{pos}/#{size}#{before} @ #{dump(after_)}>"
    end
  end

  # every non-ASCII byte as \xHH (CRuby dumps the raw byte window)
  defp dump(b) do
    body =
      for <<c <- b>>, into: "" do
        if c < 0x80,
          do: c |> then(&Corundum.Str.inspect(<<&1>>)) |> binary_part(1, byte_size(Corundum.Str.inspect(<<c>>)) - 2),
          else: "\\x" <> String.pad_leading(Integer.to_string(c, 16), 2, "0")
      end

    "\"" <> body <> "\""
  end

end
