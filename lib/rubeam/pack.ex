defmodule RuBEAM.Pack do
  @moduledoc """
  Array#pack / String#unpack for the common directives: integers
  (C c S s L l Q q n N v V, with `<` / `>` / `_` / `!` modifiers), U (UTF-8),
  a A Z (strings), H h (hex), m (base64; m0 strict), x (NUL). Counts are a
  number or `*`.
  """

  alias RuBEAM.RubyError

  # directive -> {bits, signed?, endianness}
  @ints %{?C => {8, false, :big}, ?c => {8, true, :big}, ?S => {16, false, :native}, ?s => {16, true, :native},
          ?L => {32, false, :native}, ?l => {32, true, :native}, ?Q => {64, false, :native}, ?q => {64, true, :native},
          ?J => {64, false, :native}, ?j => {64, true, :native},
          ?n => {16, false, :big}, ?N => {32, false, :big}, ?v => {16, false, :little}, ?V => {32, false, :little}}

  def parse(fmt) do
    fmt |> String.replace(~r/\s+/, "") |> String.to_charlist() |> tokens([])
  end

  defp tokens([], acc), do: Enum.reverse(acc)

  defp tokens([d | rest], acc) do
    {mods, rest} = Enum.split_while(rest, &(&1 in ~c"<>_!"))

    {count, rest} =
      case rest do
        [?* | r] -> {:star, r}
        _ -> case Enum.split_while(rest, &(&1 in ?0..?9)) do
               {[], r} -> {nil, r}
               {ds, r} -> {List.to_integer(ds), r}
             end
      end

    endian = cond do
      ?< in mods -> :little
      ?> in mods -> :big
      true -> nil
    end

    tokens(rest, [{d, count, endian} | acc])
  end

  defp int_spec(d, endian) do
    {bits, signed, e} = Map.fetch!(@ints, d)
    {bits, signed, endian || e}
  end

  # --- pack -------------------------------------------------------------------

  @doc "to_f: what makes a float of an object that's a number (a Rational), or nil"
  def pack(items, fmt, to_f \\ fn x -> x end)
  def pack([s], "m0", _) when is_binary(s), do: Base.encode64(s)

  def pack(items, fmt, to_f) do
    {out, _} =
      Enum.reduce(parse(fmt), {[], items}, fn
        # `@n`: pad with NULs (or truncate) to absolute offset n
        {?@, count, _}, {out, items} ->
          bin = IO.iodata_to_binary(out)
          n = if is_integer(count), do: count, else: 0
          size = byte_size(bin)
          {if(n >= size, do: [bin, :binary.copy(<<0>>, n - size)], else: binary_part(bin, 0, n)), items}

        {d, count, _endian}, {out, items} when d in ~c"EeGgDdFf" ->
          n = case count do
            :star -> length(items)
            nil -> 1
            n -> n
          end

          {now, rest} = Enum.split(items, n)
          {[out, for(f <- now, into: "", do: float_bin(d, packed_float(f, to_f)))], rest}

        {d, count, endian}, {out, items} ->
          {bin, items} = pack1(d, count, endian, items)
          {[out, bin], items}
      end)

    IO.iodata_to_binary(out)
  end

  defp pack1(d, count, endian, items) when is_map_key(@ints, d) do
    n = case count do
      :star -> length(items)
      nil -> 1
      n -> n
    end

    {now, rest} = Enum.split(items, n)
    {bits, _signed, e} = int_spec(d, endian)
    {for(i <- now, into: "", do: int_bin(i, bits, e)), rest}
  end

  defp pack1(?U, count, _e, items) do
    n = if count == :star, do: length(items), else: count || 1
    {now, rest} = Enum.split(items, n)
    {for(c <- now, into: "", do: <<c::utf8>>), rest}
  end

  defp pack1(d, count, _e, [s | rest]) when d in ~c"aAZ" do
    s = to_string(s)

    bin =
      case count do
        :star -> if d == ?Z, do: s <> <<0>>, else: s
        nil -> pad(s, 1, d)
        n -> pad(s, n, d)
      end

    {bin, rest}
  end

  defp pack1(?H, count, _e, [s | rest]) do
    hex = if count in [nil, :star], do: s, else: String.slice(s, 0, count)
    hex = if rem(byte_size(hex), 2) == 1, do: hex <> "0", else: hex
    {Base.decode16!(hex, case: :mixed), rest}
  end

  defp pack1(?h, count, e, [s | rest]) do
    swapped = s |> String.graphemes() |> Enum.chunk_every(2) |> Enum.map_join(&Enum.reverse/1)
    pack1(?H, count, e, [swapped | rest])
  end

  defp pack1(?m, 0, _e, [s | rest]), do: {Base.encode64(s), rest}

  defp pack1(?m, count, _e, [s | rest]) do
    per_line = case count do
      n when is_integer(n) and n >= 3 -> div(n, 3) * 3
      _ -> 45
    end

    lines = for <<chunk::binary-size(^per_line) <- s>>, do: Base.encode64(chunk) <> "\n"
    tail_len = rem(byte_size(s), per_line)
    tail = if tail_len > 0, do: Base.encode64(binary_part(s, byte_size(s) - tail_len, tail_len)) <> "\n", else: ""
    {IO.iodata_to_binary([lines, tail]), rest}
  end

  # quoted-printable, its lines broken after `count` characters (as CRuby's qpencode)
  defp pack1(?M, count, _e, [s | rest]) do
    s = if is_binary(s), do: s, else: RuBEAM.Interpreter.to_s(s, nil)
    {IO.iodata_to_binary(qp(s, if(is_integer(count) and count > 1, do: count, else: 72), 0, nil, [])), rest}
  end

  defp pack1(?x, count, _e, items), do: {:binary.copy(<<0>>, if(is_integer(count), do: count, else: 1)), items}
  defp pack1(d, _c, _e, _items), do: RubyError.raise!("ArgumentError", "unknown pack directive '#{<<d>>}'")

  defp pad(s, n, d) do
    if byte_size(s) >= n,
      do: binary_part(s, 0, n),
      else: s <> :binary.copy(if(d == ?A, do: " ", else: <<0>>), n - byte_size(s))
  end

  defp int_bin(i, bits, :little), do: <<i::little-size(bits)>>
  defp int_bin(i, bits, :native), do: <<i::native-size(bits)>>
  defp int_bin(i, bits, _), do: <<i::big-size(bits)>>

  # --- unpack -----------------------------------------------------------------

  # (infinities and NaN aren't floats to the BEAM: their bits)
  @single %{:infinity => 0x7F800000, :neg_infinity => 0xFF800000, {:nan} => 0x7FC00000}
  @double %{:infinity => 0x7FF0000000000000, :neg_infinity => 0xFFF0000000000000, {:nan} => 0x7FF8000000000000}
  defp packed_float(x, _) when is_integer(x) do
    with n when is_integer(n) <- RuBEAM.Builtins.float_range(x), do: n * 1.0
  end

  defp packed_float(x, _) when is_float(x), do: x
  defp packed_float(x, to_f), do: to_f.(x)

  # (past the largest that 32 bits hold)
  defp float_bin(d, f) when is_float(f) and abs(f) > 3.4028234663852886e38 and d in ~c"eFfg",
    do: float_bin(d, if(f > 0, do: :infinity, else: :neg_infinity))

  defp float_bin(d, f) when is_map_key(@single, f) and d in ~c"eFf", do: <<@single[f]::little-32>>
  defp float_bin(?g, f) when is_map_key(@single, f), do: <<@single[f]::big-32>>
  defp float_bin(?G, f) when is_map_key(@double, f), do: <<@double[f]::big-64>>
  defp float_bin(_, f) when is_map_key(@double, f), do: <<@double[f]::little-64>>
  defp float_bin(_, x) when not is_float(x),
    do: RubyError.raise!("TypeError", "can't convert #{if x in [nil, true, false], do: inspect(x), else: RuBEAM.Values.class_of(x)} into Float")

  defp float_bin(d, f) when d in ~c"EDd", do: <<f::float-little-64>>
  defp float_bin(?G, f), do: <<f::float-big-64>>
  defp float_bin(d, f) when d in ~c"eFf", do: <<f::float-little-32>>
  defp float_bin(?g, f), do: <<f::float-big-32>>

  defp float_val(d, <<f::float-little-64>>) when d in ~c"EDd", do: f
  defp float_val(?G, <<f::float-big-64>>), do: f
  defp float_val(d, <<f::float-little-32>>) when d in ~c"eFf", do: f
  defp float_val(?g, <<f::float-big-32>>), do: f
  # (all ones in the exponent: an infinity, or NaN)
  defp float_val(d, <<n::little-64>>) when d in ~c"EDd", do: special(<<n::64>>)
  defp float_val(d, <<n::little-32>>) when d in ~c"eFf", do: special(<<n::32>>)
  defp float_val(_, b), do: special(b)

  defp special(<<s::1, _::8, 0::23>>), do: if(s == 0, do: :infinity, else: :neg_infinity)
  defp special(<<s::1, _::11, 0::52>>), do: if(s == 0, do: :infinity, else: :neg_infinity)
  defp special(_), do: {:nan}

  defp qp(<<>>, _len, n, _prev, acc), do: if(n > 0, do: [acc, "=\n"], else: acc)

  defp qp(<<c, rest::binary>>, len, n, prev, acc) do
    {out, n, prev} =
      cond do
        c == ?\n -> {if(prev in ~c" \t", do: "=\n\n", else: "\n"), 0, c}
        c > 126 or c == ?= or (c < 32 and c != ?\t) -> {[?=, Base.encode16(<<c>>)], n + 3, nil}
        true -> {c, n + 1, c}
      end

    if n > len, do: qp(rest, len, 0, ?\n, [acc, out, "=\n"]), else: qp(rest, len, n, prev, [acc, out])
  end

  # base64 as Ruby reads it: what isn't in the alphabet is skipped, and `=` ends
  # it, but only where padding can be. (Well-formed input: Elixir's own.)
  defp unb64(s, nil, []) do
    case Base.decode64(s, ignore: :whitespace) do
      {:ok, bin} -> bin
      :error -> unb64(s, [], [])
    end
  end

  defp unb64(<<c, rest::binary>>, group, acc) do
    case {b64(c), group} do
      {nil, [_, _ | _]} when c == ?= -> [acc, b64_end(group)]
      {nil, _} -> unb64(rest, group, acc)
      {v, [z, y, x]} -> unb64(rest, [], [acc, <<x::6, y::6, z::6, v::6>>])
      {v, _} -> unb64(rest, [v | group], acc)
    end
  end

  defp unb64(<<>>, group, acc), do: [acc, b64_end(group)]

  defp b64_end([z, y, x]), do: <<x::6, y::6, div(z, 4)::4>>
  defp b64_end([y, x]), do: <<x::6, div(y, 16)::2>>
  defp b64_end(_), do: []

  defp b64(c) when c in ?A..?Z, do: c - ?A
  defp b64(c) when c in ?a..?z, do: c - ?a + 26
  defp b64(c) when c in ?0..?9, do: c - ?0 + 52
  defp b64(?+), do: 62
  defp b64(?/), do: 63
  defp b64(_), do: nil

  # (what follows a broken escape stays as it is)
  defp unqp(<<"=\r\n", rest::binary>>, acc), do: unqp(rest, acc)
  defp unqp(<<"=\n", rest::binary>>, acc), do: unqp(rest, acc)

  defp unqp(<<"=", hex::binary-size(2), rest::binary>> = all, acc) do
    case Base.decode16(hex, case: :mixed) do
      {:ok, c} -> unqp(rest, [acc, c])
      :error -> [acc, all]
    end
  end

  defp unqp(<<"=", _::binary>> = all, acc), do: [acc, all]
  defp unqp(<<c, rest::binary>>, acc), do: unqp(rest, [acc, c])
  defp unqp(<<>>, acc), do: acc

  # (what Base64 and the verifiers use, without reading the format each time)
  def unpack(s, "m0"), do: s |> then(&unpack1(?m, 0, nil, &1)) |> elem(0)

  def unpack(s, fmt) do
    orig = s

    {out, _} =
      Enum.reduce(parse(fmt), {[], s}, fn
        # `@n`: continue at absolute offset n of the whole string
        {?@, count, _}, {out, _rest} ->
          n = min(if(is_integer(count), do: count, else: 0), byte_size(orig))
          {out, binary_part(orig, n, byte_size(orig) - n)}

        {d, count, _}, {out, s} when d in ~c"EeGgDdFf" ->
          size = if d in ~c"EGDd", do: 8, else: 4
          n = case count do
            :star -> div(byte_size(s), size)
            nil -> 1
            n -> n
          end

          {vals, s} =
            Enum.map_reduce(1..max(n, 1)//1, s, fn _, s ->
              if byte_size(s) >= size,
                do: {float_val(d, binary_part(s, 0, size)), binary_part(s, size, byte_size(s) - size)},
                else: {nil, s}
            end)

          {out ++ Enum.take(vals, n), s}

        {d, count, endian}, {out, s} ->
          {vals, s} = unpack1(d, count, endian, s)
          {out ++ vals, s}
      end)

    out
  end

  defp unpack1(d, count, endian, s) when is_map_key(@ints, d) do
    {bits, signed, e} = int_spec(d, endian)
    size = div(bits, 8)
    n = case count do
      :star -> div(byte_size(s), size)
      nil -> 1
      n -> n
    end

    Enum.map_reduce(1..n//1, s, fn _, s ->
      case s do
        <<chunk::binary-size(^size), rest::binary>> -> {int_val(chunk, bits, signed, e), rest}
        _ -> {nil, s}
      end
    end)
  end

  defp unpack1(?U, count, _e, s) do
    cs = String.to_charlist(s)
    n = if count == :star, do: length(cs), else: count || 1
    {now, rest} = Enum.split(cs, n)
    {now, List.to_string(rest)}
  end

  # Z*: up to the first NUL, which is consumed too
  defp unpack1(?Z, :star, _e, s) do
    case :binary.split(s, <<0>>) do
      [v, rest] -> {[v], rest}
      [v] -> {[v], ""}
    end
  end

  defp unpack1(d, count, _e, s) when d in ~c"aAZ" do
    n = case count do
      :star -> byte_size(s)
      nil -> 1
      n -> min(n, byte_size(s))
    end

    <<now::binary-size(^n), rest::binary>> = s

    v = case d do
      ?A -> String.trim_trailing(now, " ") |> String.trim_trailing(<<0>>)
      ?Z -> now |> :binary.split(<<0>>) |> hd()
      ?a -> now
    end

    {[v], rest}
  end

  defp unpack1(?H, count, _e, s) do
    hex = Base.encode16(s, case: :lower)
    n = if count in [nil, :star], do: (if count == nil, do: 1, else: byte_size(hex)), else: count
    {[String.slice(hex, 0, n)], binary_part(s, min(div(n + 1, 2), byte_size(s)), byte_size(s) - min(div(n + 1, 2), byte_size(s)))}
  end

  defp unpack1(?M, _count, _e, s), do: {[s |> unqp([]) |> IO.iodata_to_binary()], ""}
  defp unpack1(?m, 0, _e, s) do
    case RuBEAM.Native.Digest.decode64(s) do
      bin when is_binary(bin) -> {[bin], ""}
      nil -> RuBEAM.RubyError.raise!("ArgumentError", "invalid base64")
    end
  end

  defp unpack1(?m, _count, _e, s), do: {[s |> unb64(nil, []) |> IO.iodata_to_binary()], ""}
  defp unpack1(?x, count, _e, s), do: (n = if(is_integer(count), do: count, else: 1); {[], binary_part(s, n, byte_size(s) - n)})
  defp unpack1(d, _c, _e, _s), do: RubyError.raise!("ArgumentError", "unknown unpack directive '#{<<d>>}'")

  defp int_val(chunk, bits, true, :little), do: (<<v::little-signed-size(^bits)>> = chunk; v)
  defp int_val(chunk, bits, false, :little), do: (<<v::little-unsigned-size(^bits)>> = chunk; v)
  defp int_val(chunk, bits, true, :native), do: (<<v::native-signed-size(^bits)>> = chunk; v)
  defp int_val(chunk, bits, false, :native), do: (<<v::native-unsigned-size(^bits)>> = chunk; v)
  defp int_val(chunk, bits, true, _), do: (<<v::big-signed-size(^bits)>> = chunk; v)
  defp int_val(chunk, bits, false, _), do: (<<v::big-unsigned-size(^bits)>> = chunk; v)
end
