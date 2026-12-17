defmodule Corundum.Encoding do
  @moduledoc """
  Strings are UTF-8 (or binary: bytes that aren't valid UTF-8), following
  ZRuby's model. Other encodings exist only at the boundary:
  `str.encode("UTF-8", "Shift_JIS")` turns bytes read from somewhere into a
  string, and `str.encode("Shift_JIS")` turns a string into bytes to write.
  Nothing else (indexing, regexps, the native shims) sees non-UTF-8 data. One
  end of every conversion is UTF-8; `Encoding::US_ASCII` is UTF-8. There is no
  per-string tag: a string is "binary" exactly when it isn't valid UTF-8.

  Supported: UTF-8, US-ASCII, ASCII-8BIT/BINARY, ISO-8859-1, UTF-16LE/BE,
  UTF-32LE/BE, Shift_JIS, Windows-31J (CP932) and EUC-JP. The Japanese tables
  in `priv/encodings` were dumped from CRuby (`String#encode`, both
  directions), so conversions give CRuby's result.
  """

  @table_dir Path.expand("../../priv/encodings", __DIR__)
  @table_names ~w(shift_jis windows-31j euc-jp)
  for name <- @table_names, do: @external_resource(Path.join(@table_dir, name <> ".txt"))
  @external_resource Path.join(@table_dir, "windows-31j.encode")

  # name -> {bytes => codepoint, codepoint => bytes}
  #
  # Stored as an encoded term, not as a map literal: a literal map of ~29k
  # entries lands in every AST it is referenced from, and both the Elixir type
  # checker and the Erlang backend then spend seconds on it. The binary literal
  # costs nothing to compile; it is decoded once, on the first non-UTF-8
  # conversion, and cached in persistent_term.
  @tables_bin (
    for name <- @table_names, into: %{} do
      pairs =
        for line <- String.split(File.read!(Path.join(@table_dir, name <> ".txt")), "\n", trim: true) do
          [src, cp] = String.split(line, " ")
          {Base.decode16!(src, case: :lower), String.to_integer(cp, 16)}
        end

      rev = Enum.reduce(Enum.reverse(pairs), %{}, fn {b, c}, acc -> Map.put(acc, c, b) end)

      # `<name>.encode`: codepoints CRuby encodes to a later duplicate
      # (CP932 prefers the IBM extension rows to NEC's)
      ovr = Path.join(@table_dir, name <> ".encode")

      rev =
        if File.exists?(ovr) do
          for line <- String.split(File.read!(ovr), "\n", trim: true), into: rev do
            [cp, b] = String.split(line, " ")
            {String.to_integer(cp, 16), Base.decode16!(b, case: :lower)}
          end
        else
          rev
        end

      {name, {Map.new(pairs), rev}}
    end
    |> :erlang.term_to_binary()
  )

  @aliases %{
    "utf-8" => :utf8, "utf8" => :utf8, "utf_8" => :utf8, "cesu-8" => :utf8,
    "us-ascii" => :ascii, "ascii" => :ascii, "us_ascii" => :ascii, "ansi_x3.4-1968" => :ascii,
    "ascii-8bit" => :binary, "binary" => :binary, "ascii_8bit" => :binary,
    "iso-8859-1" => :latin1, "iso8859-1" => :latin1, "iso_8859_1" => :latin1, "latin1" => :latin1,
    "utf-16le" => {:utf16, :little}, "utf_16le" => {:utf16, :little},
    "utf-16be" => {:utf16, :big}, "utf_16be" => {:utf16, :big}, "utf-16" => {:utf16, :bom},
    "utf_16" => {:utf16, :bom},
    "utf-32le" => {:utf32, :little}, "utf_32le" => {:utf32, :little},
    "utf-32be" => {:utf32, :big}, "utf_32be" => {:utf32, :big},
    "shift_jis" => "shift_jis", "sjis" => "windows-31j",
    "windows-31j" => "windows-31j", "windows_31j" => "windows-31j", "cp932" => "windows-31j",
    "csWindows31J" => "windows-31j", "mswin31j" => "windows-31j",
    "euc-jp" => "euc-jp", "euc_jp" => "euc-jp", "eucjp" => "euc-jp"
  }

  @names %{
    :utf8 => "UTF-8", :ascii => "US-ASCII", :binary => "ASCII-8BIT", :latin1 => "ISO-8859-1",
    {:utf16, :little} => "UTF-16LE", {:utf16, :big} => "UTF-16BE", {:utf16, :bom} => "UTF-16",
    {:utf32, :little} => "UTF-32LE", {:utf32, :big} => "UTF-32BE",
    "shift_jis" => "Shift_JIS", "windows-31j" => "Windows-31J", "euc-jp" => "EUC-JP"
  }

  @doc "Encoding name (string, symbol-ish `{:sym, _}` from `Encoding::X`) -> internal id"
  def lookup({:sym, s}), do: lookup(s)
  def lookup({:encoding, s}), do: lookup(s)

  def lookup(name) when is_binary(name), do: lookup(name, nil)

  defp lookup({:sym, s}, other), do: lookup(s, other)
  defp lookup({:encoding, s}, other), do: lookup(s, other)

  defp lookup(name, other) do
    Map.get(@aliases, String.downcase(name)) ||
      Corundum.RubyError.raise!("Encoding::ConverterNotFoundError", "code converter not found (#{other || name})")
  end

  defp label({:sym, s}), do: s
  defp label({:encoding, s}), do: s
  defp label(s), do: s

  def name(id), do: @names[id]

  @doc "Encoding.name_list: every name and alias Corundum knows"
  def name_list do
    (Map.values(@names) ++ ["BINARY", "ASCII", "CP932", "SJIS", "eucJP"]) |> Enum.uniq()
  end

  @doc "Encoding.find(name) -> {:encoding, canonical name}; ArgumentError when unknown"
  def find(name) do
    n = label(name)

    case Map.get(@aliases, String.downcase(n)) do
      nil -> Corundum.RubyError.raise!("ArgumentError", "unknown encoding name - #{n}")
      id -> {:encoding, name(id)}
    end
  end

  @doc "Canonical name for an `Encoding::X` constant (unknown names are kept); US-ASCII is UTF-8."
  def canonical(const) do
    case Map.get(@aliases, String.downcase(const)) do
      nil -> const
      :ascii -> "UTF-8"
      id -> name(id)
    end
  end

  @doc "`Encoding::X` -> an Encoding value; constants that aren't encodings stay symbols"
  def constant(const) do
    case Map.get(@aliases, String.downcase(const)) do
      nil -> {:sym, const}
      _ -> {:encoding, canonical(const)}
    end
  end

  @doc "`String#encoding`: UTF-8, or ASCII-8BIT for bytes that aren't valid UTF-8"
  def of(s), do: if(String.valid?(s), do: "UTF-8", else: "ASCII-8BIT")

  @doc "`String#force_encoding`: only UTF-8 and binary are tags (US-ASCII means UTF-8)."
  def force(s, enc) do
    case lookup(enc) do
      id when id in [:utf8, :binary, :ascii] -> s
      id ->
        n = name(id)
        Corundum.RubyError.raise!("ArgumentError",
          "a String is UTF-8 or ASCII-8BIT; convert #{n} bytes with encode(\"UTF-8\", \"#{n}\")")
    end
  end

  @doc """
  `str.encode(to, from, **opts)`. Options: `invalid: :replace`,
  `undef: :replace`, `replace: str`.
  """
  def encode(s, to, from, opts \\ %{}) do
    pair = "#{label(from)} to #{label(to)}"
    to = lookup(to, pair)
    from = lookup(from, pair)

    cond do
      # binary bytes need a named source encoding
      from == :utf8 and to == :utf8 and not String.valid?(s) and not is_map_key(opts, :invalid) ->
        decode(s, :binary, opts)

      # one end of a conversion is UTF-8 (ZRuby): no Shift_JIS -> EUC-JP
      from not in [:utf8, :ascii, :binary] and to not in [:utf8, :ascii, :binary] and from != to ->
        Corundum.RubyError.raise!("Encoding::ConverterNotFoundError", "code converter not found (#{pair})")

      true ->
        s |> decode(from, opts) |> encode_to(to, opts)
    end
  end

  def valid_utf8?(s), do: String.valid?(s)

  def scrub(s, rep \\ "�"), do: String.replace_invalid(s, rep)

  # --- bytes in `from` -> UTF-8 -------------------------------------------------------

  defp decode(s, :utf8, opts), do: check_utf8(s, opts)
  defp decode(s, :ascii, opts), do: single(s, "US-ASCII", opts, &(&1 < 0x80), :invalid)
  defp decode(s, :binary, opts), do: single(s, "ASCII-8BIT", opts, &(&1 < 0x80), :undef)
  defp decode(s, :latin1, _opts), do: :unicode.characters_to_binary(s, :latin1)

  defp decode(s, {:utf16, :bom}, opts) do
    case s do
      <<0xFE, 0xFF, rest::binary>> -> decode(rest, {:utf16, :big}, opts)
      <<0xFF, 0xFE, rest::binary>> -> decode(rest, {:utf16, :little}, opts)
      _ -> decode(s, {:utf16, :big}, opts)
    end
  end

  defp decode(s, {kind, endian} = id, opts) when kind in [:utf16, :utf32] do
    case :unicode.characters_to_binary(s, {kind, endian}) do
      bin when is_binary(bin) -> bin
      {:error, ok, bad} -> ok <> fail(:invalid, first_bytes(bad, 2), name(id), opts) <> decode(drop(bad, 2), id, opts)
      {:incomplete, ok, bad} -> ok <> fail(:incomplete, bad, name(id), opts)
    end
  end

  defp decode(s, table, opts) when is_binary(table) do
    {map, _} = tables()[table]
    IO.iodata_to_binary(mb(s, table, map, opts, []))
  end

  defp check_utf8(s, opts) do
    if String.valid?(s), do: s, else: scrub_with(s, opts)
  end

  defp scrub_with(s, opts) do
    case opts do
      %{invalid: :replace} -> String.replace_invalid(s, Map.get(opts, :replace, "�"))
      _ ->
        {_, <<b, _::binary>>} = String.split_at(s, String.length(String.replace_invalid(s, "\0")))
        fail(:invalid, <<b>>, "UTF-8", opts)
    end
  end

  defp single(s, enc, opts, ok?, kind) do
    for <<b <- s>>, into: "", do: if(ok?.(b), do: <<b>>, else: fail(kind, <<b>>, enc, opts, "UTF-8"))
  end

  # multibyte table decode; ASCII passes through
  defp mb(<<>>, _t, _m, _o, acc), do: Enum.reverse(acc)

  defp mb(<<b, rest::binary>>, t, m, o, acc) when b < 0x80, do: mb(rest, t, m, o, [b | acc])

  defp mb(s, t, m, o, acc) do
    n = seq_len(t, s)

    cond do
      n == 0 ->
        mb(drop(s, 1), t, m, o, [fail(:invalid, first_bytes(s, 1), name(t), o) | acc])

      byte_size(s) < n ->
        Enum.reverse([fail(:incomplete, s, name(t), o) | acc])

      true ->
        seq = binary_part(s, 0, n)

        case m do
          %{^seq => cp} -> mb(drop(s, n), t, m, o, [<<cp::utf8>> | acc])
          _ ->
            if valid_trail?(t, seq),
              do: mb(drop(s, n), t, m, o, [fail(:undef, seq, name(t), o, "UTF-8") | acc]),
              else: mb(drop(s, 1), t, m, o, [fail({:followed, binary_part(seq, 1, 1)}, first_bytes(s, 1), name(t), o) | acc])
        end
    end
  end

  # length of the sequence a lead byte starts (0: not a lead byte)
  defp seq_len(t, <<b, _::binary>>) when t in ["shift_jis", "windows-31j"] do
    cond do
      b in 0xA1..0xDF -> 1
      b in 0x81..0x9F or b in 0xE0..0xFC -> 2
      true -> 0
    end
  end

  defp seq_len("euc-jp", <<b, _::binary>>) do
    cond do
      b == 0x8E -> 2
      b == 0x8F -> 3
      b in 0xA1..0xFE -> 2
      true -> 0
    end
  end

  defp valid_trail?(_t, <<_>>), do: false
  defp valid_trail?(t, <<_, c>>) when t in ["shift_jis", "windows-31j"], do: c in 0x40..0x7E or c in 0x80..0xFC
  defp valid_trail?("euc-jp", seq), do: seq |> drop(1) |> :binary.bin_to_list() |> Enum.all?(&(&1 in 0xA1..0xFE))

  defp tables do
    case :persistent_term.get({__MODULE__, :tables}, :none) do
      :none -> load_tables()
      tables -> tables
    end
  end

  defp load_tables do
    tables = :erlang.binary_to_term(@tables_bin)
    :persistent_term.put({__MODULE__, :tables}, tables)
    tables
  end

  # --- UTF-8 -> bytes in `to` --------------------------------------------------------

  defp encode_to(s, :utf8, _opts), do: s
  defp encode_to(s, :binary, _opts), do: s
  defp encode_to(s, :ascii, opts), do: chars(s, opts, "US-ASCII", fn c -> if c < 0x80, do: <<c>> end)
  defp encode_to(s, :latin1, opts), do: chars(s, opts, "ISO-8859-1", fn c -> if c < 0x100, do: <<c>> end)
  defp encode_to(s, {:utf16, :bom}, _opts), do: <<0xFE, 0xFF>> <> :unicode.characters_to_binary(s, :utf8, {:utf16, :big})
  defp encode_to(s, {kind, endian}, _opts), do: :unicode.characters_to_binary(s, :utf8, {kind, endian})

  defp encode_to(s, table, opts) when is_binary(table) do
    {_, rev} = tables()[table]
    chars(s, opts, name(table), fn c -> if c < 0x80, do: <<c>>, else: Map.get(rev, c) end)
  end

  defp chars(s, opts, enc, f) do
    for <<c::utf8 <- s>>, into: "" do
      f.(c) || fail(:undef, <<c::utf8>>, "UTF-8", opts, enc, true)
    end
  end

  # --- errors (CRuby's messages) -----------------------------------------------------

  defp fail(kind, bytes, enc, opts, to \\ nil, encoding_out \\ false)

  defp fail(kind, bytes, enc, opts, to, encoding_out) do
    key = if kind == :undef, do: :undef, else: :invalid
    show = fn b -> "\"" <> Enum.map_join(:binary.bin_to_list(b), &dump_byte/1) <> "\"" end

    case opts do
      %{^key => :replace} ->
        rep = Map.get(opts, :replace, if(encoding_out, do: "?", else: "�"))
        rep

      _ ->
        shown = "\"" <> Enum.map_join(:binary.bin_to_list(bytes), &dump_byte/1) <> "\""

        case kind do
          :undef when encoding_out ->
            cp = bytes |> String.to_charlist() |> hd()
            Corundum.RubyError.raise!("Encoding::UndefinedConversionError",
              "U+#{String.pad_leading(Integer.to_string(cp, 16), 4, "0")} from UTF-8 to #{to}")

          :undef ->
            Corundum.RubyError.raise!("Encoding::UndefinedConversionError", "#{shown} from #{enc} to #{to || "UTF-8"}")

          :incomplete ->
            Corundum.RubyError.raise!("Encoding::InvalidByteSequenceError", "incomplete #{shown} on #{enc}")

          :invalid ->
            Corundum.RubyError.raise!("Encoding::InvalidByteSequenceError", "#{shown} on #{enc}")

          {:followed, next} ->
            Corundum.RubyError.raise!("Encoding::InvalidByteSequenceError", "#{shown} followed by #{show.(next)} on #{enc}")
        end
    end
  end

  # String#dump style
  defp dump_byte(c) when c in [?", ?\\], do: <<?\\, c>>
  defp dump_byte(c) when c in 0x20..0x7E, do: <<c>>
  defp dump_byte(c), do: "\\x" <> String.pad_leading(Integer.to_string(c, 16), 2, "0")

  defp first_bytes(s, n), do: binary_part(s, 0, min(n, byte_size(s)))
  defp drop(s, n), do: binary_part(s, min(n, byte_size(s)), byte_size(s) - min(n, byte_size(s)))
end
