defmodule RuBEAM.Native.JSON do
  @moduledoc """
  JSON for shims/json.rb. Parsing is OTP's `:json` decoder with ordered
  objects (Ruby hashes keep insertion order); generation is written here to
  match the json gem's output byte for byte (float format, escaping, the
  `pretty_generate` layout).

  `generate` takes a tree the Ruby side has already reduced to core values:
  Hash, Array, String, Integer, Float, nil, true, false, Symbol, and
  `JSON::Fragment` objects (raw JSON from a custom `to_json`).
  """

  alias RuBEAM.{Obj, RubyError, Values}

  # ---------------------------------------------------------------------------
  # parse

  # what would make something else of the document (the gem's other options only let
  # more of them in, and those raise a ParserError here)
  @not_here ~w(object_class array_class decimal_class create_additions)

  def parse(src, opts \\ {:hash, []}) when is_binary(src) do
    o = opts(opts)
    sym? = o["symbolize_names"] == true
    for k <- @not_here, o[k] not in [nil, false], do: RubyError.raise!("NotImplementedError", "JSON.parse on RuBEAM doesn't take #{k}: make those objects of what it returns")

    twice? = o["allow_duplicate_key"] == true

    max =
      case o do
        %{"max_nesting" => n} -> if(is_integer(n) and n > 0, do: n, else: :infinity)
        _ -> 100
      end

    # What's being read is {how deep it is, its elements so far}.
    # (counted when something is in it, as the gem does: an empty array may be one deeper)
    deep = &RubyError.raise!("JSON::NestingError", "nesting of #{&1} is too deep")
    start = fn {d, _} -> if d > max, do: deep.(d), else: {d + 1, []} end

    decoders = %{
      object_start: start,
      object_push: fn k, v, {d, acc} -> if d > max, do: deep.(d), else: {d, [{if(sym?, do: {:sym, k}, else: k), v} | acc]} end,
      object_finish: fn {_, acc}, old -> {hash(acc, twice?), old} end,
      array_start: start,
      array_push: fn v, {d, acc} -> if d > max, do: deep.(d), else: {d, [v | acc]} end,
      array_finish: fn {_, acc}, old -> {Enum.reverse(acc), old} end,
      null: nil
    }

    try do
      case :json.decode(src, {0, nil}, decoders) do
        {v, _, rest} ->
          if String.trim(rest) == "",
            do: floats(v),
            else: parse_error("unexpected token at '#{String.slice(String.trim(rest), 0, 20)}'")
      end
    rescue
      e in ErlangError -> parse_error(describe(e.original, src))
      e in ArgumentError -> parse_error(Exception.message(e))
    end
  end

  # :json gives integers for "1" and floats for "1.0", like Ruby
  defp floats(v), do: v

  # the pairs, the last first. (A key given twice, where it may be, has its first place and
  # its last value)
  defp hash([], _), do: {:hash, []}
  defp hash([_] = pairs, _), do: {:hash, pairs}

  defp hash(rev, twice?) do
    last = List.foldl(rev, %{}, fn {k, v}, m -> if is_map_key(m, k), do: m, else: Map.put(m, k, v) end)
    pairs = Enum.reverse(rev)

    cond do
      map_size(last) == length(rev) ->
        Values.mh({:hash, pairs})

      twice? ->
        Values.mh({:hash, for({k, _} <- Enum.uniq_by(pairs, &elem(&1, 0)), do: {k, Map.fetch!(last, k)})})

      true ->
        [k | _] = Enum.map(pairs, &elem(&1, 0)) -- Map.keys(last)
        parse_error("duplicate key #{with({:sym, s} <- k, do: s) |> inspect()}")
    end
  end

  defp describe({:unexpected_end, _}, _), do: "unexpected end of input"
  defp describe({:invalid_byte, b}, _), do: "unexpected character: '#{<<b>>}'"
  defp describe({:unexpected_sequence, s}, _), do: "unexpected token at '#{s}'"
  defp describe(other, _), do: "unexpected token (#{inspect(other)})"

  defp parse_error(msg), do: RubyError.raise!("JSON::ParserError", msg)

  defp opts({:mhash, _, _} = h), do: opts(RuBEAM.Values.hn(h))
  defp opts({:hash, pairs}), do: Map.new(pairs, fn {{:sym, k}, v} -> {k, v}; {k, v} -> {k, v} end)
  defp opts(nil), do: %{}

  # ---------------------------------------------------------------------------
  # generate

  def generate(v, opts \\ {:hash, []}) do
    o = opts(opts)

    if o["pretty"] == true,
      do: IO.iodata_to_binary(pretty(v, 0)),
      else: IO.iodata_to_binary(enc(v))
  end

  @fallback {:sym, "fallback"}

  @doc """
  What ActiveSupport's encoder makes of a value that is all core values (keys
  Strings and Symbols), escaped for HTML and JavaScript as asked; :fallback for
  any other (an object has its `as_json`).
  """
  def encode_plain(v, html?, js?) do
    if plain?(v) do
      json = IO.iodata_to_binary(enc(v))
      if (html? or js?) and escapes?(json, html?, js?), do: IO.iodata_to_binary(escaped(json, html?, js?, [])), else: json
    else
      @fallback
    end
  end

  @doc "JSON.generate's text of a value that is all core values, or :fallback: the others have their #to_json"
  def generate_plain(v), do: if(plain?(v), do: IO.iodata_to_binary(enc(v)), else: @fallback)

  @doc """
  The objects in v that have a #to_json of their own, in the order generate_with/2 meets
  them; :fallback when it holds something else (a key that's an object, a subclass of Hash).
  """
  def objects(v), do: catch_other(fn -> v |> objects([]) |> Enum.reverse() end)

  defp catch_other(f) do
    f.()
  catch
    :other -> @fallback
  end

  defp objects(v, acc) when is_binary(v) or is_number(v) or is_boolean(v) or v == nil, do: acc
  defp objects({:sym, _}, acc), do: acc
  defp objects(l, acc) when is_list(l), do: Enum.reduce(l, acc, &objects/2)
  defp objects({:hash, p}, acc), do: Enum.reduce(p, acc, fn {k, v}, acc -> if(is_binary(k) or match?({:sym, _}, k), do: objects(v, acc), else: throw(:other)) end)
  defp objects({:mhash, _, _} = h, acc), do: objects(RuBEAM.Values.hn(h), acc)
  defp objects({:class, _} = c, acc), do: [c | acc]
  defp objects(%Obj{class: c, ivars: iv} = o, acc) when c != "JSON::Fragment" and not is_map_key(iv, :__value__), do: [o | acc]
  defp objects(_, _), do: throw(:other)

  @doc "JSON.generate's text of v, `texts` in place of the objects that objects/1 gave"
  def generate_with(v, texts) do
    {json, []} = with_texts(v, texts)
    IO.iodata_to_binary(json)
  end

  defp with_texts(l, texts) when is_list(l) do
    {items, texts} = Enum.map_reduce(l, texts, &with_texts/2)
    {["[", Enum.intersperse(items, ","), "]"], texts}
  end

  defp with_texts({:hash, p}, texts) do
    {items, texts} = Enum.map_reduce(p, texts, fn {k, v}, texts -> with({json, texts} <- with_texts(v, texts), do: {[key(k), ":", json], texts}) end)
    {["{", Enum.intersperse(items, ","), "}"], texts}
  end

  defp with_texts({:mhash, _, _} = h, texts), do: with_texts(RuBEAM.Values.hn(h), texts)
  defp with_texts({:class, _}, [text | texts]), do: {text, texts}
  defp with_texts(%Obj{}, [text | texts]), do: {text, texts}
  defp with_texts(v, texts), do: {enc(v), texts}

  @doc "Would JSON give v back as it is? (nil, booleans, numbers, and Strings, Arrays and Hashes with String keys; of no subclass)"
  def round_trips?(v) when is_binary(v) or is_integer(v) or is_float(v) or is_boolean(v) or v == nil, do: true
  def round_trips?(l) when is_list(l), do: Enum.all?(l, &round_trips?/1)
  def round_trips?({:hash, p}), do: Enum.all?(p, fn {k, v} -> is_binary(k) and round_trips?(v) end)
  def round_trips?({:mhash, _, _} = h), do: round_trips?(RuBEAM.Values.hn(h))
  def round_trips?(_), do: false

  defp plain?(v) when is_binary(v) or is_integer(v) or is_float(v) or is_boolean(v) or v == nil, do: true
  defp plain?({:sym, _}), do: true
  defp plain?(l) when is_list(l), do: Enum.all?(l, &plain?/1)
  defp plain?({:hash, p}), do: Enum.all?(p, fn {k, v} -> (is_binary(k) or match?({:sym, _}, k)) and plain?(v) end)
  defp plain?({:dhash, p, _}), do: plain?({:hash, RuBEAM.Values.held(p)})
  defp plain?({:mhash, _, _} = h), do: plain?(RuBEAM.Values.hn(h))
  defp plain?(%Obj{class: c, ivars: %{__value__: v}}) when c in ["ActiveSupport::SafeBuffer", "ActiveSupport::HashWithIndifferentAccess"], do: plain?(v)
  defp plain?(_), do: false

  # (U+2028 and U+2029 are E2 80 A8 and E2 80 A9)
  defp escapes?(<<c, _::binary>>, true, _) when c in [?<, ?>, ?&], do: true
  defp escapes?(<<0xE2, 0x80, c, _::binary>>, _, true) when c in [0xA8, 0xA9], do: true
  defp escapes?(<<_, r::binary>>, html?, js?), do: escapes?(r, html?, js?)
  defp escapes?(<<>>, _, _), do: false

  defp escaped(<<?<, r::binary>>, true, js?, acc), do: escaped(r, true, js?, [acc, "\\u003c"])
  defp escaped(<<?>, r::binary>>, true, js?, acc), do: escaped(r, true, js?, [acc, "\\u003e"])
  defp escaped(<<?&, r::binary>>, true, js?, acc), do: escaped(r, true, js?, [acc, "\\u0026"])
  defp escaped(<<0xE2, 0x80, 0xA8, r::binary>>, html?, true, acc), do: escaped(r, html?, true, [acc, "\\u2028"])
  defp escaped(<<0xE2, 0x80, 0xA9, r::binary>>, html?, true, acc), do: escaped(r, html?, true, [acc, "\\u2029"])
  defp escaped(<<c, r::binary>>, html?, js?, acc), do: escaped(r, html?, js?, [acc, c])
  defp escaped(<<>>, _, _, acc), do: acc

  defp enc(nil), do: "null"
  defp enc(true), do: "true"
  defp enc(false), do: "false"
  defp enc(i) when is_integer(i), do: Integer.to_string(i)
  defp enc(f) when is_float(f), do: float(f)
  defp enc(a) when a in [:infinity, :neg_infinity], do: RubyError.raise!("JSON::GeneratorError", "Infinity not allowed in JSON")
  defp enc({:nan}), do: RubyError.raise!("JSON::GeneratorError", "NaN not allowed in JSON")
  defp enc(s) when is_binary(s), do: str(s)
  defp enc({:sym, s}), do: str(s)
  defp enc(l) when is_list(l), do: ["[", Enum.map_intersperse(l, ",", &enc/1), "]"]
  defp enc({:hash, pairs}), do: ["{", Enum.map_intersperse(pairs, ",", fn {k, v} -> [key(k), ":", enc(v)] end), "}"]
  defp enc({:dhash, p, _}), do: enc({:hash, RuBEAM.Values.held(p)})
  defp enc({:mhash, _, _} = h), do: enc(RuBEAM.Values.hn(h))
  defp enc(%Obj{class: "JSON::Fragment", ivars: %{"@json": j}}), do: j
  # (a String or Hash of a class of its own: SafeBuffer, HashWithIndifferentAccess)
  defp enc(%Obj{ivars: %{__value__: v}}), do: enc(v)
  defp enc(other), do: str(inspect(other))

  defp pretty(l, d) when is_list(l) and l != [] do
    ind = indent(d + 1)
    ["[\n", Enum.map_intersperse(l, ",\n", &[ind, pretty(&1, d + 1)]), "\n", indent(d), "]"]
  end

  defp pretty({:hash, pairs}, d) when pairs != [] do
    ind = indent(d + 1)
    ["{\n", Enum.map_intersperse(pairs, ",\n", fn {k, v} -> [ind, key(k), ": ", pretty(v, d + 1)] end), "\n", indent(d), "}"]
  end

  defp pretty({:dhash, p, _}, d), do: pretty({:hash, RuBEAM.Values.held(p)}, d)
  defp pretty({:mhash, _, _} = h, d), do: pretty(RuBEAM.Values.hn(h), d)
  defp pretty(v, _d), do: enc(v)

  defp indent(d), do: String.duplicate("  ", d)

  # the json gem's float format: Ruby's, but `1e+20` (no ".0") and exponents
  # from -1 to -9 written out (`0.00000015`)
  defp float(f) do
    case String.split(Values.num_to_s(f), "e") do
      [plain] ->
        plain

      [m, e] ->
        exp = String.to_integer(e)
        m = String.replace_suffix(m, ".0", "")

        if exp < 0 and exp >= -9 do
          {sign, m} = if String.starts_with?(m, "-"), do: {"-", String.slice(m, 1..-1//1)}, else: {"", m}
          digits = String.replace(m, ".", "")
          sign <> "0." <> String.duplicate("0", -exp - 1) <> digits
        else
          m <> "e" <> (if exp < 0, do: "-", else: "+") <> Integer.to_string(abs(exp))
        end
    end
  end

  defp key(k) when is_binary(k), do: str(k)
  defp key({:sym, k}), do: str(k)
  defp key(k) when is_integer(k), do: str(Integer.to_string(k))
  defp key(k) when is_float(k), do: str(float(k))
  defp key(nil), do: str("")
  defp key(k) when is_boolean(k), do: str(to_string(k))
  # (of a class that inherits String)
  defp key(%Obj{ivars: %{__value__: k}}) when is_binary(k), do: str(k)
  defp key(k), do: str(inspect(k))

  # the json gem's default escaping: ", \, control characters; UTF-8 kept as is
  defp str(s) do
    unless String.valid?(s), do: RubyError.raise!("JSON::GeneratorError", "source sequence is illegal/malformed utf-8")
    [?", if(as_is?(s), do: s, else: esc(s, [])), ?"]
  end

  defp as_is?(<<c, r::binary>>) when c >= 0x20 and c != ?" and c != ?\\, do: as_is?(r)
  defp as_is?(r), do: r == <<>>

  defp esc(<<>>, acc), do: Enum.reverse(acc)
  defp esc(<<?", r::binary>>, acc), do: esc(r, ["\\\"" | acc])
  defp esc(<<?\\, r::binary>>, acc), do: esc(r, ["\\\\" | acc])
  defp esc(<<?\n, r::binary>>, acc), do: esc(r, ["\\n" | acc])
  defp esc(<<?\r, r::binary>>, acc), do: esc(r, ["\\r" | acc])
  defp esc(<<?\t, r::binary>>, acc), do: esc(r, ["\\t" | acc])
  defp esc(<<?\f, r::binary>>, acc), do: esc(r, ["\\f" | acc])
  defp esc(<<?\b, r::binary>>, acc), do: esc(r, ["\\b" | acc])

  defp esc(<<c, r::binary>>, acc) when c < 0x20,
    do: esc(r, ["\\u" <> String.pad_leading(Integer.to_string(c, 16), 4, "0") |> String.downcase() | acc])

  defp esc(<<c, r::binary>>, acc), do: esc(r, [c | acc])
end
