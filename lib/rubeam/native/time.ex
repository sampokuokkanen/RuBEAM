defmodule RuBEAM.Native.Time do
  @moduledoc """
  Native half of the `Time` shim (`shims/time.rb`). A Time is epoch
  nanoseconds plus a UTC offset in seconds (and whether it is UTC); calendar
  fields, `strftime` and the HTTP/RFC 2822/ISO 8601 formats are computed here
  with OTP's `:calendar`.
  """

  @epoch :calendar.datetime_to_gregorian_seconds({{1970, 1, 1}, {0, 0, 0}})
  @days ~w(Sunday Monday Tuesday Wednesday Thursday Friday Saturday)
  @months ~w(January February March April May June July August September October November December)
  @day_names List.to_tuple(@days)
  @month_names List.to_tuple(@months)

  def now_ns, do: :os.system_time(:nanosecond)

  @doc "a Time of epoch ns at an offset; no offset: UTC"
  def build(time, ns, off), do: %{time | ivars: %{"@__ns": ns, "@__off": off || 0, "@__utc": off == nil}}

  @doc "The local UTC offset (seconds) at epoch second `sec`"
  # Kept for the 15 minutes of UTC that `sec` is in, for the TZ it was computed
  # under: a zone's offset changes only at a transition, and those fall on whole
  # or half local hours of offsets that are multiples of 15 minutes, so on a
  # quarter hour of UTC too. (Time.now: 1.1 µs, CRuby 0.08; the OS's local time
  # conversion is 0.4 of it.)
  def local_offset(sec) do
    window = Integer.floor_div(sec, 900)
    tz = :os.getenv(~c"TZ")

    case :persistent_term.get({__MODULE__, :offset}, nil) do
      {^window, ^tz, off} ->
        off

      _ ->
        off = local_offset_now(sec)
        :persistent_term.put({__MODULE__, :offset}, {window, tz, off})
        off
    end
  end

  @doc false
  def local_offset_now(sec) do
    utc = :calendar.system_time_to_universal_time(sec, :second)
    local = :calendar.universal_time_to_local_time(utc)
    :calendar.datetime_to_gregorian_seconds(local) - :calendar.datetime_to_gregorian_seconds(utc)
  end

  @doc "The local zone's abbreviation (e.g. \"JST\"), from the TZ database via date(1), once"
  def local_zone do
    case :persistent_term.get({__MODULE__, :zone}, nil) do
      nil ->
        zone =
          case System.get_env("TZ") do
            "UTC" -> "UTC"
            _ -> (try do: String.trim(to_string(:os.cmd(~c"date +%Z"))), rescue: (_ -> ""))
          end

        :persistent_term.put({__MODULE__, :zone}, zone)
        zone

      z ->
        z
    end
  end

  @doc "[year, month, day, hour, min, sec, wday, yday] of epoch ns at offset `off`"
  def civil(ns, off) do
    sec = Integer.floor_div(ns, 1_000_000_000) + off
    {{y, mo, d}, {h, mi, s}} = :calendar.gregorian_seconds_to_datetime(sec + @epoch)
    wday = rem(:calendar.day_of_the_week({y, mo, d}), 7)
    yday = :calendar.date_to_gregorian_days({y, mo, d}) - :calendar.date_to_gregorian_days({y, 1, 1}) + 1
    [y, mo, d, h, mi, s, wday, yday]
  end

  @doc "Epoch ns of a civil time at offset `off` (out-of-range fields carry, as in Ruby)"
  def from_civil(y, mo, d, h, mi, s, off) do
    {y, mo} = {y + Integer.floor_div(mo - 1, 12), Integer.mod(mo - 1, 12) + 1}
    days = :calendar.date_to_gregorian_days({y, mo, 1}) + d - 1
    sec = days * 86_400 + h * 3600 + mi * 60 - @epoch - off
    {whole, frac} = split_sec(s)
    (sec + whole) * 1_000_000_000 + frac
  end

  defp split_sec(s) when is_integer(s), do: {s, 0}

  defp split_sec(s) when is_float(s) do
    whole = floor(s)
    {whole, round((s - whole) * 1_000_000_000)}
  end

  @doc "Epoch ns of a Float of seconds: of its exact value, as in Ruby (multiplied as a Float, a time of today is 100 ns off)"
  def float_ns(f) do
    {n, d} = Float.ratio(f)
    Integer.floor_div(n * 1_000_000_000, d)
  end

  # --- strftime ----------------------------------------------------------------

  # (the directives most formats are made of, without flags, are written as they're read: 1.3 -> 0.15 us for a
  # date; the first that isn't among them leaves it all to render/3)
  def strftime(ns, off, utc, zone, fmt) do
    with true <- ns > 0,
         sec = div(ns, 1_000_000_000) + off,
         true <- sec >= 0 and sec < 200_000_000_000,
         days = div(sec, 86_400),
         sec = rem(sec, 86_400),
         text when is_binary(text) <- quick(fmt, date(days), div(sec, 3600), rem(sec, 3600), days, <<>>) do
      text
    else
      _ -> strftime(ns, off, utc, zone, fmt, {0, 1})
    end
  end

  # days since 1970 -> {y, mo, d} (the civil_from_days everyone uses, for days that aren't negative)
  defp date(days) do
    z = days + 719_468
    era = div(z, 146_097)
    doe = z - era * 146_097
    yoe = div(doe - div(doe, 1460) + div(doe, 36_524) - div(doe, 146_096), 365)
    doy = doe - (365 * yoe + div(yoe, 4) - div(yoe, 100))
    mp = div(5 * doy + 2, 153)
    d = doy - div(153 * mp + 2, 5) + 1
    if mp < 10, do: {yoe + era * 400, mp + 3, d}, else: {yoe + era * 400 + 1, mp - 9, d}
  end

  defp quick(<<?%, c, rest::binary>>, {y, mo, d} = ymd, h, s, days, acc) do
    case c do
      ?Y -> quick(rest, ymd, h, s, days, <<acc::binary, pad4(y)::binary>>)
      ?m -> quick(rest, ymd, h, s, days, <<acc::binary, two(mo)::16>>)
      ?d -> quick(rest, ymd, h, s, days, <<acc::binary, two(d)::16>>)
      ?H -> quick(rest, ymd, h, s, days, <<acc::binary, two(h)::16>>)
      ?M -> quick(rest, ymd, h, s, days, <<acc::binary, two(div(s, 60))::16>>)
      ?S -> quick(rest, ymd, h, s, days, <<acc::binary, two(rem(s, 60))::16>>)
      ?B -> quick(rest, ymd, h, s, days, <<acc::binary, elem(@month_names, mo - 1)::binary>>)
      ?b -> quick(rest, ymd, h, s, days, <<acc::binary, binary_part(elem(@month_names, mo - 1), 0, 3)::binary>>)
      ?A -> quick(rest, ymd, h, s, days, <<acc::binary, elem(@day_names, rem(days + 4, 7))::binary>>)
      ?a -> quick(rest, ymd, h, s, days, <<acc::binary, binary_part(elem(@day_names, rem(days + 4, 7)), 0, 3)::binary>>)
      ?y -> quick(rest, ymd, h, s, days, <<acc::binary, two(rem(y, 100))::16>>)
      ?I -> quick(rest, ymd, h, s, days, <<acc::binary, two(hour12(h))::16>>)
      ?p -> quick(rest, ymd, h, s, days, <<acc::binary, ampm(h)::binary>>)
      ?F -> quick(rest, ymd, h, s, days, <<acc::binary, pad4(y)::binary, ?-, two(mo)::16, ?-, two(d)::16>>)
      ?T -> quick(rest, ymd, h, s, days, <<acc::binary, two(h)::16, ?:, two(div(s, 60))::16, ?:, two(rem(s, 60))::16>>)
      ?R -> quick(rest, ymd, h, s, days, <<acc::binary, two(h)::16, ?:, two(div(s, 60))::16>>)
      ?- -> quick_bare(rest, ymd, h, s, days, acc)
      _ -> nil
    end
  end

  # (a % with nothing after it is an error)
  defp quick("%", _, _, _, _, _), do: nil
  defp quick(<<c, rest::binary>>, ymd, h, s, days, acc), do: quick(rest, ymd, h, s, days, <<acc::binary, c>>)
  defp quick(<<>>, _, _, _, _, acc), do: acc

  # (`%-d`, `%-m`: no zero in front)
  defp quick_bare(<<c, rest::binary>>, {_, mo, d} = ymd, h, s, days, acc) when c in ~c"dmHI" do
    n = case c, do: (?d -> d; ?m -> mo; ?H -> h; ?I -> hour12(h))
    quick(rest, ymd, h, s, days, <<acc::binary, Integer.to_string(n)::binary>>)
  end

  defp quick_bare(_, _, _, _, _, _), do: nil

  @doc "of a Rational of nanoseconds: `%12N` shows what is finer than one"
  def strftime_exact(num, den, off, utc, zone, fmt),
    do: strftime(Integer.floor_div(num, den), off, utc, zone, fmt, {Integer.mod(num, den), den})

  defp strftime(ns, off, utc, zone, fmt, finer) do
    [y, mo, d, h, mi, s, wday, yday] = civil(ns, off)
    nsec = Integer.mod(ns, 1_000_000_000)
    t = %{y: y, mo: mo, d: d, h: h, mi: mi, s: s, wday: wday, yday: yday, nsec: nsec, finer: finer, off: off, utc: utc, zone: zone, ns: ns, fmt: fmt}
    render(fmt, t, [])
  end

  @doc "As a database column holds it, in UTC: `2026-01-02 03:04:05.123456`, or without a fraction if there's none"
  def db(ns) do
    s = strftime(ns, 0, true, "UTC", "%Y-%m-%d %H:%M:%S")

    case div(Integer.mod(ns, 1_000_000_000), 1000) do
      0 -> s
      us -> <<s::binary, ?., two(div(us, 10_000))::16, two(rem(div(us, 100), 100))::16, two(rem(us, 100))::16>>
    end
  end

  @doc "Time#iso8601 with 0 to 9 digits of the second's fraction, of a time after 1970"
  def iso8601(ns, off, utc, digits) do
    plain = strftime(ns, off, utc, nil, "%Y-%m-%d %H:%M:%S")
    n = byte_size(plain) - 9
    <<date::binary-size(^n), ?\s, time::binary>> = plain

    frac =
      if digits == 0,
        do: "",
        else: "." <> (rem(ns, 1_000_000_000) |> Integer.to_string() |> String.pad_leading(9, "0") |> binary_part(0, digits))

    <<date::binary, ?T, time::binary, frac::binary, if(utc, do: "Z", else: offset(off, 1))::binary>>
  end

  defp two(n), do: (?0 + div(n, 10)) * 256 + ?0 + rem(n, 10)
  defp pad4(y) when y > 999, do: Integer.to_string(y)
  defp pad4(y), do: y |> Integer.to_string() |> String.pad_leading(4, "0")

  @doc """
  `2026-01-02 03:04:05.123456` -> epoch ns, were it UTC, or nil for any other
  form and for a field that isn't in range: Time.new says what's wrong with those.
  """
  def parse_plain(<<y::binary-size(4), ?-, mo::binary-size(2), ?-, d::binary-size(2), sep, h::binary-size(2), ?:, mi::binary-size(2), ?:, s::binary-size(2), rest::binary>>, precision)
      when sep in [?\s, ?T] and is_integer(precision) and precision >= 0 do
    with y when y != nil <- digits(y, 0), mo when mo in 1..12 <- digits(mo, 0), d when d in 1..31 <- digits(d, 0),
         h when h in 0..23 <- digits(h, 0), mi when mi in 0..59 <- digits(mi, 0), s when s in 0..59 <- digits(s, 0),
         frac when frac != nil <- fraction(rest, precision) do
      from_civil(y, mo, d, h, mi, s, 0) + frac
    else
      _ -> nil
    end
  end

  def parse_plain(_, _), do: nil

  defp digits(<<c, rest::binary>>, n) when c in ?0..?9, do: digits(rest, n * 10 + c - ?0)
  defp digits(<<>>, n), do: n
  defp digits(_, _), do: nil

  defp fraction(<<>>, _), do: 0
  defp fraction(<<?., c, rest::binary>>, precision) when c in ?0..?9, do: fraction(<<c, rest::binary>>, min(precision, 9), 100_000_000, 0)
  defp fraction(_, _), do: nil

  # (digits past the precision are dropped)
  defp fraction(<<c, rest::binary>>, left, unit, ns) when c in ?0..?9 do
    if left > 0, do: fraction(rest, left - 1, div(unit, 10), ns + (c - ?0) * unit), else: fraction(rest, 0, 0, ns)
  end

  defp fraction(<<>>, _, _, ns), do: ns
  defp fraction(_, _, _, _), do: nil

  defp render(<<>>, _t, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  defp render(<<"%", rest::binary>>, t, acc) do
    {flags, rest} = take_flags(rest, "")
    {width, rest} = take_width(rest, "")
    {colons, rest} = take_colons(rest, 0)

    case rest do
      <<c::utf8, rest::binary>> ->
        out = directive(<<c::utf8>>, flags, width, colons, t)
        render(rest, t, [out | acc])

      <<>> when colons > 0 ->
        render(<<>>, t, ["%" <> String.duplicate(":", colons) | acc])

      <<>> ->
        RuBEAM.RubyError.raise!("ArgumentError", "invalid format: #{t.fmt}")
    end
  end

  defp render(<<c::utf8, rest::binary>>, t, acc), do: render(rest, t, [<<c::utf8>> | acc])

  defp take_flags(<<c, rest::binary>>, acc) when c in [?-, ?0, ?^, ?#, ?_], do: take_flags(rest, acc <> <<c>>)
  defp take_flags(rest, acc), do: {acc, rest}
  defp take_width(<<c, rest::binary>>, acc) when c in ?0..?9, do: take_width(rest, acc <> <<c>>)
  defp take_width(rest, ""), do: {nil, rest}
  defp take_width(rest, acc), do: {String.to_integer(acc), rest}
  defp take_colons(<<":", rest::binary>>, n), do: take_colons(rest, n + 1)
  defp take_colons(rest, n), do: {n, rest}

  defp num(v, width, flags, pad \\ "0") do
    cond do
      String.contains?(flags, "-") -> Integer.to_string(v)
      String.contains?(flags, "_") -> String.pad_leading(Integer.to_string(v), width, " ")
      String.contains?(flags, "0") -> String.pad_leading(Integer.to_string(v), width, "0")
      true -> String.pad_leading(Integer.to_string(v), width, pad)
    end
  end

  defp text(s, flags) do
    cond do
      String.contains?(flags, "^") -> String.upcase(s)
      String.contains?(flags, "#") -> swapcase(s)
      true -> s
    end
  end

  defp swapcase(s), do: if(s == String.upcase(s), do: String.downcase(s), else: String.upcase(s))

  defp directive(c, flags, width, colons, t) do
    w = fn default -> width || default end

    case c do
      "Y" -> if(t.y < 0 and width == nil, do: "-" <> pad4(-t.y), else: num(t.y, w.(4), flags))
      "C" -> num(div(t.y, 100), w.(2), flags)
      "y" -> num(rem(t.y, 100), w.(2), flags)
      "m" -> num(t.mo, w.(2), flags)
      "B" -> text(Enum.at(@months, t.mo - 1), flags)
      "b" -> text(String.slice(Enum.at(@months, t.mo - 1), 0, 3), flags)
      "h" -> text(String.slice(Enum.at(@months, t.mo - 1), 0, 3), flags)
      "d" -> num(t.d, w.(2), flags)
      "e" -> num(t.d, w.(2), flags, " ")
      "j" -> num(t.yday, w.(3), flags)
      "H" -> num(t.h, w.(2), flags)
      "k" -> num(t.h, w.(2), flags, " ")
      "I" -> num(hour12(t.h), w.(2), flags)
      "l" -> num(hour12(t.h), w.(2), flags, " ")
      "M" -> num(t.mi, w.(2), flags)
      "S" -> num(t.s, w.(2), flags)
      "L" -> frac(t, width || 3)
      "N" -> frac(t, width || 9)
      "p" -> if(String.contains?(flags, "#"), do: ampm(t.h) |> String.downcase(), else: ampm(t.h))
      "P" -> ampm(t.h) |> String.downcase()
      "A" -> text(Enum.at(@days, t.wday), flags)
      "a" -> text(String.slice(Enum.at(@days, t.wday), 0, 3), flags)
      "u" -> Integer.to_string(if t.wday == 0, do: 7, else: t.wday)
      "w" -> Integer.to_string(t.wday)
      "s" -> Integer.to_string(Integer.floor_div(t.ns, 1_000_000_000))
      "z" -> offset(t.off, colons)
      "Z" -> text(if(t.utc, do: "UTC", else: t.zone || ""), flags)
      "F" -> render("%Y-%m-%d", t, [])
      "T" -> render("%H:%M:%S", t, [])
      "X" -> render("%H:%M:%S", t, [])
      "D" -> render("%m/%d/%y", t, [])
      "x" -> render("%m/%d/%y", t, [])
      "R" -> render("%H:%M", t, [])
      "r" -> render("%I:%M:%S %p", t, [])
      "c" -> render("%a %b %e %H:%M:%S %Y", t, [])
      "n" -> "\n"
      "t" -> "\t"
      "%" -> "%"
      other -> "%" <> other
    end
  end

  defp hour12(h), do: (case rem(h, 12), do: (0 -> 12; x -> x))
  defp ampm(h), do: if(h < 12, do: "AM", else: "PM")

  defp frac(%{nsec: nsec}, digits) when digits <= 9, do: nsec |> Integer.to_string() |> String.pad_leading(9, "0") |> binary_part(0, digits)

  defp frac(%{nsec: nsec, finer: {n, d}}, digits) do
    unit = Integer.pow(10, digits - 9)
    Integer.to_string(nsec * unit + div(n * unit, d)) |> String.pad_leading(digits, "0")
  end

  @doc "+0900 / +09:00 / +09:00:00"
  def offset(off, colons \\ 0) do
    sign = if off < 0, do: "-", else: "+"
    a = abs(off)
    {h, m, s} = {div(a, 3600), div(rem(a, 3600), 60), rem(a, 60)}
    p = &String.pad_leading(Integer.to_string(&1), 2, "0")

    case colons do
      0 -> sign <> p.(h) <> p.(m)
      1 -> sign <> p.(h) <> ":" <> p.(m)
      _ -> sign <> p.(h) <> ":" <> p.(m) <> ":" <> p.(s)
    end
  end

  # --- parsing -------------------------------------------------------------------

  @mon Map.new(Enum.with_index(~w(jan feb mar apr may jun jul aug sep oct nov dec), 1))

  @doc "Time.httpdate: `Sun, 06 Nov 1994 08:49:37 GMT` -> epoch ns, or nil"
  def parse_httpdate(s) do
    case Regex.run(~r/\A\s*(?:[A-Za-z]{3},\s+)?(\d{1,2})[\s-]([A-Za-z]{3})[\s-](\d{2,4})\s+(\d{2}):(\d{2}):(\d{2})\s+GMT\s*\z/, s) do
      [_, d, mon, y, h, mi, sec] -> civil_ns(y, mon, d, h, mi, sec, 0)
      nil -> parse_asctime(s)
    end
  end

  defp parse_asctime(s) do
    case Regex.run(~r/\A\s*[A-Za-z]{3}\s+([A-Za-z]{3})\s+(\d{1,2})\s+(\d{2}):(\d{2}):(\d{2})\s+(\d{4})\s*\z/, s) do
      [_, mon, d, h, mi, sec, y] -> civil_ns(y, mon, d, h, mi, sec, 0)
      nil -> nil
    end
  end

  @doc "Time.rfc2822: `Sun, 06 Nov 1994 08:49:37 +0900` -> [epoch ns, offset], or nil"
  def parse_rfc2822(s) do
    re = ~r/\A\s*(?:[A-Za-z]{3},\s*)?(\d{1,2})\s+([A-Za-z]{3})\s+(\d{2,4})\s+(\d{2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4}|UT|GMT|[A-Z]{1,3})\s*\z/

    case Regex.run(re, s) do
      [_, d, mon, y, h, mi, sec, zone] ->
        off = zone_offset(zone)
        if ns = civil_ns(y, mon, d, h, mi, if(sec == "", do: "0", else: sec), off), do: [ns, off]

      nil ->
        nil
    end
  end

  @doc "Time.iso8601/xmlschema: `2026-12-15T10:20:30.5+09:00` -> [epoch ns, offset | nil (local)], or nil"
  def parse_iso8601(s) do
    re = ~r/\A\s*(-?\d{4,})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}):(\d{2})(\.\d+)?)?\s*(Z|[+-]\d{2}:?\d{2})?\s*\z/i

    case Regex.run(re, s) do
      nil ->
        nil

      [_ | parts] ->
        [y, mo, d, h, mi, sec, frac, zone] = parts ++ List.duplicate("", 8 - length(parts))
        off = if zone == "", do: nil, else: zone_offset(zone)
        local_off = off || local_offset(from_civil(int(y), int(mo), int(d), int(h), int(mi), int(sec), 0) |> div(1_000_000_000))
        ns = from_civil(int(y), int(mo), int(d), int(h), int(mi), int(sec), local_off)
        fns = if frac == "", do: 0, else: frac |> String.trim_leading(".") |> String.pad_trailing(9, "0") |> binary_part(0, 9) |> String.to_integer()
        [ns + fns, off]
    end
  end

  defp int(""), do: 0
  defp int(s), do: String.to_integer(s)

  defp civil_ns(y, mon, d, h, mi, sec, off) do
    with m when m != nil <- @mon[String.downcase(mon)], true <- int(d) in 1..31 do
      y = String.to_integer(y)
      y = cond do
        y < 50 -> y + 2000
        y < 100 -> y + 1900
        true -> y
      end

      from_civil(y, m, String.to_integer(d), String.to_integer(h), String.to_integer(mi), String.to_integer(sec), off)
    else
      _ -> nil
    end
  end

  defp zone_offset(z) do
    case String.upcase(z) do
      zz when zz in ["Z", "UT", "GMT", "UTC"] -> 0
      "EST" -> -5 * 3600
      "EDT" -> -4 * 3600
      "CST" -> -6 * 3600
      "CDT" -> -5 * 3600
      "MST" -> -7 * 3600
      "MDT" -> -6 * 3600
      "PST" -> -8 * 3600
      "PDT" -> -7 * 3600
      <<sign, h::binary-size(2), rest::binary>> when sign in [?+, ?-] ->
        m = rest |> String.trim_leading(":") |> int()
        (if sign == ?-, do: -1, else: 1) * (String.to_integer(h) * 3600 + m * 60)
      _ -> 0
    end
  end

  # --- Date (shims/date.rb): days as Julian Day Numbers ---
  # JD of 0000-01-01 (proleptic Gregorian), :calendar's day 0
  @jd0 1_721_060

  @doc "[y, m, d] -> jd, or nil when invalid. Negative m/d count from the end"
  def jd_from_civil(y, m, d) when is_integer(y) and is_integer(m) and is_integer(d) do
    m = if m < 0, do: 13 + m, else: m

    if m in 1..12 and y >= 0 do
      last = :calendar.last_day_of_the_month(y, m)
      d = if d < 0, do: last + d + 1, else: d
      if d in 1..last, do: :calendar.date_to_gregorian_days(y, m, d) + @jd0
    end
  end

  def jd_from_civil(_, _, _), do: nil

  def civil_from_jd(jd) do
    {y, m, d} = :calendar.gregorian_days_to_date(jd - @jd0)
    [y, m, d]
  end

  @doc "0 = Sunday, like Date#wday"
  def wday(jd), do: rem(jd + 1, 7)

  def yday(jd) do
    {y, _, _} = :calendar.gregorian_days_to_date(jd - @jd0)
    jd - @jd0 - :calendar.date_to_gregorian_days(y, 1, 1) + 1
  end

  def leap?(y), do: :calendar.is_leap_year(y)
  def days_in_month(y, m), do: :calendar.last_day_of_the_month(y, m)

  @doc "[cwyear, cweek]"
  def cweek(jd) do
    {y, w} = :calendar.iso_week_number(:calendar.gregorian_days_to_date(jd - @jd0))
    [y, w]
  end

  @doc "nanoseconds since the epoch at UTC midnight of jd"
  def jd_to_ns(jd), do: (jd - 2_440_588) * 86_400 * 1_000_000_000

  @doc "jd of an epoch time (seconds) at a UTC offset"
  def jd_from_epoch(sec, off), do: Integer.floor_div(sec + off, 86_400) + 2_440_588

  def today_jd do
    sec = :os.system_time(:second)
    jd_from_epoch(sec, local_offset(sec))
  end
end
