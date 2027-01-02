defmodule RuBEAM.Native.Number do
  @moduledoc """
  Numbers as ActiveSupport::NumberHelper writes them (shims/patches/active_support/number_helper):
  rounded half up, with a separator and a delimiter. Rails does it with BigDecimal, a string
  at a time: 34 us here.
  """
  alias RuBEAM.Obj

  @doc "[the number without its sign, whether it's negative], or nil when Rails has to write it"
  def rounded(number, precision, separator, delimiter, as_decimal \\ false) do
    with {c, e} when e in -400..400 <- number |> decimal() |> first_16(as_decimal and is_float(number)) do
      shift = e + precision
      units = abs(c)
      units = if shift >= 0, do: units * Integer.pow(10, shift), else: half_up(units, Integer.pow(10, -shift))
      digits = units |> Integer.to_string() |> String.pad_leading(precision + 1, "0")
      whole = byte_size(digits) - precision
      left = delimited(binary_part(digits, 0, whole), delimiter)
      text = if precision == 0, do: left, else: <<left::binary, separator::binary, binary_part(digits, whole, precision)::binary>>
      [text, c < 0 and units != 0]
    else
      _ -> nil
    end
  end

  @doc "an Integer with a delimiter every three digits, or nil for what only says it's one (a Duration)"
  def delimit(n, _) when not is_integer(n), do: nil
  def delimit(n, delimiter) when n < 0, do: "-" <> delimit(-n, delimiter)
  def delimit(n, delimiter), do: delimited(Integer.to_string(n), delimiter)

  # `kept`: [format, negative format, unit, precision, separator, delimiter] (NumberConverter.__format). Each gives
  # nil when Rails has to write it

  @doc "number_to_currency"
  def currency(number, [format, negative, unit, precision, separator, delimiter]) when is_binary(format) and is_binary(negative) and is_binary(unit),
    do: with([text, minus?] <- rounded(number, precision, separator, delimiter, true), do: fill(if(minus?, do: negative, else: format), text, unit))

  def currency(_, _), do: nil

  @doc "number_to_percentage"
  def percentage(number, [format, _, _, precision, separator, delimiter]) when is_binary(format),
    do: with([text, minus?] <- rounded(number, precision, separator, delimiter), do: fill(format, if(minus?, do: "-" <> text, else: text), "%u"))

  def percentage(_, _), do: nil

  @doc "number_to_rounded"
  def plain(number, [_, _, _, precision, separator, delimiter]),
    do: with([text, minus?] <- rounded(number, precision, separator, delimiter), do: if(minus?, do: "-" <> text, else: text))

  @doc "a format's %n and %u filled in; nil for a text that gsub would read as more (`\\\\1`)"
  def fill(format, number, unit) do
    if :binary.match(unit, "\\") == :nomatch and :binary.match(number, "\\") == :nomatch,
      do: format |> :binary.replace("%n", number, [:global]) |> :binary.replace("%u", unit, [:global])
  end

  defp half_up(n, d), do: div(n + div(d, 2), d)

  defp decimal(n) when is_integer(n), do: {n, 0}
  defp decimal(%Obj{class: "BigDecimal", ivars: %{"@__c": c, "@__e": e, "@__special": nil}}), do: {c, e}

  # (its shortest text, as Float#to_s has it: "-12.5", "1.0e-7")
  defp decimal(n) when is_float(n) do
    {m, e} =
      case :binary.split(:erlang.float_to_binary(n, [:short]), "e") do
        [m, e] -> {m, String.to_integer(e)}
        [m] -> {m, 0}
      end

    [whole, part] = :binary.split(m, ".")
    {String.to_integer(whole <> part), e - byte_size(part)}
  end

  defp decimal(_), do: nil

  # a Float made a BigDecimal, as number_to_currency does first
  defp first_16({c, e}, true) when abs(c) >= 10_000_000_000_000_000, do: first_16({div(c, 10), e + 1}, true)
  defp first_16(d, _), do: d

  defp delimited(digits, nil), do: digits
  defp delimited(digits, ""), do: digits

  defp delimited(digits, delimiter) do
    case rem(byte_size(digits), 3) do
      0 -> threes(digits, delimiter)
      n when n == byte_size(digits) -> digits
      n -> <<first::binary-size(^n), rest::binary>> = digits; <<first::binary, delimiter::binary, threes(rest, delimiter)::binary>>
    end
  end

  defp threes(<<three::binary-size(3)>>, _), do: three
  defp threes(<<three::binary-size(3), rest::binary>>, delimiter), do: <<three::binary, delimiter::binary, threes(rest, delimiter)::binary>>
end
