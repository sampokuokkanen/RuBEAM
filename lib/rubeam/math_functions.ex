defmodule RuBEAM.MathFunctions do
  @moduledoc """
  Ruby's Math, on OTP's :math: with Math::DomainError where Ruby raises it, and Infinity and NaN, which the BEAM's
  floats don't have (`:math` raises ArithmeticError). Numbers come in as they are; an answer is a float.

  `gamma` is there for whole numbers, and `lgamma` isn't: OTP has neither.
  """
  import Bitwise
  alias RuBEAM.RubyError

  @one ~w(sqrt cbrt log2 log10 sin cos tan asin acos atan sinh cosh tanh asinh acosh atanh exp log1p expm1 erf erfc gamma frexp)
  @two ~w(atan2 hypot ldexp)
  @names @one ++ @two ++ ["log"]
  def names, do: @names
  def own?(f), do: f in @names

  @doc "f of the arguments; nil when Math has no f"
  def call(f, [x]) when f in @one, do: if(x == {:nan}, do: if(f == "frexp", do: [{:nan}, 0], else: {:nan}), else: one(f, x))
  def call("hypot", [x, y]) when x in [:infinity, :neg_infinity] or y in [:infinity, :neg_infinity], do: :infinity
  def call("ldexp", [_, n]) when is_atom(n) or n == {:nan}, do: RubyError.raise!("RangeError", "float #{Map.get(%{infinity: "Inf", neg_infinity: "-Inf"}, n, "NaN")} out of range of integer")
  def call("ldexp", [_, n]) when is_float(n) and (n >= 9223372036854775808.0 or n < -9223372036854775808.0),
    do: RubyError.raise!("RangeError", "float #{RuBEAM.Builtins.format("%.10g", [n], nil)} out of range of integer")
  def call("ldexp", [x, n]) when is_number(n), do: if(x == {:nan}, do: x, else: two("ldexp", x, int(trunc(n))))
  def call(f, [x, y]) when f in @two, do: if({:nan} in [x, y], do: {:nan}, else: two(f, x, y))
  def call("log", [x]), do: if(x == {:nan}, do: x, else: log(x, "log"))

  # (a zero, as Ruby has it: of whatever base, and as the base)
  def call("log", [x, b]) do
    a = if(x == {:nan}, do: x, else: log(x, "log"))
    if b != {:nan}, do: log(b, "log")

    cond do
      b == 0 -> if(x == 0, do: {:nan}, else: -0.0)
      x == 0 -> :neg_infinity
      a == {:nan} or b == {:nan} -> {:nan}
      true -> divide(a, log(b, "log"))
    end
  end

  def call(f, args) when f in @names do
    expected = if f == "log", do: "1..2", else: if(f in @two, do: 2, else: 1)
    RubyError.raise!("ArgumentError", "wrong number of arguments (given #{length(args)}, expected #{expected})")
  end

  def call(_, _), do: nil

  defp divide(a, b) when is_number(a) and is_number(b) and b != 0, do: a / b
  defp divide(a, b) when is_number(b) and b != 0, do: if((a == :infinity) == (b > 0), do: :infinity, else: :neg_infinity)
  defp divide(a, b) when is_number(a) and is_atom(b), do: if((b == :infinity) == (a >= 0), do: 0.0, else: -0.0)
  # (by log(1))
  defp divide(a, b) when is_number(b), do: if(a == 0, do: {:nan}, else: if(a == :infinity or (is_number(a) and a > 0), do: :infinity, else: :neg_infinity))
  defp divide(_, _), do: {:nan}

  defp domain(f), do: RubyError.raise!("Math::DomainError", "Numerical argument is out of domain - #{f}")

  defp log(:infinity, _), do: :infinity
  defp log(:neg_infinity, f), do: domain(f)
  defp log(x, f) when x < 0, do: domain(f)
  defp log(x, _) when x == 0, do: :neg_infinity
  # (an integer past what a float holds)
  defp log(x, f) when is_integer(x) and x > 1 <<< 1000, do: big_log(x, f)
  defp log(x, "log"), do: :math.log(x)
  defp log(x, "log2"), do: :math.log2(x)
  defp log(x, "log10"), do: :math.log10(x)

  defp big_log(x, f) do
    k = bits(x) - 64
    m = x >>> k

    case f do
      "log" -> :math.log(m) + k * :math.log(2)
      "log2" -> :math.log2(m) + k
      "log10" -> :math.log10(m) + k * :math.log10(2)
    end
  end

  defp bits(x), do: byte_size(:binary.encode_unsigned(x)) * 8

  defp one("sqrt", :infinity), do: :infinity
  defp one("sqrt", x) when x == :neg_infinity or x < 0, do: domain("sqrt")
  defp one("sqrt", x) when x == 0, do: 0.0
  defp one("sqrt", x), do: :math.sqrt(x)
  defp one("cbrt", x) when is_atom(x), do: x
  defp one("cbrt", x) when x == 0, do: x * 1.0
  defp one("cbrt", x) when x < 0, do: -one("cbrt", -x)

  defp one("cbrt", x) do
    r = :math.pow(x, 1 / 3)
    r - (r * r * r - x) / (3 * r * r)
  end

  defp one(f, x) when f in ["log2", "log10"], do: log(x, f)
  defp one(f, x) when f in ["sin", "cos", "tan"], do: if(is_atom(x), do: {:nan}, else: apply(:math, String.to_existing_atom(f), [x]))
  defp one(f, x) when f in ["asin", "acos"], do: if(is_atom(x) or x < -1 or x > 1, do: domain(f), else: apply(:math, String.to_existing_atom(f), [x]))
  defp one("atan", x) when is_atom(x), do: signed(x, :math.pi() / 2)
  defp one("atan", x), do: :math.atan(x)
  defp one("sinh", x), do: if(is_atom(x), do: x, else: finite(:sinh, x, signed(x, :infinity)))
  defp one("cosh", x), do: if(is_atom(x), do: :infinity, else: finite(:cosh, x, :infinity))
  defp one("tanh", x), do: if(is_atom(x), do: signed(x, 1.0), else: :math.tanh(x))
  defp one("asinh", x), do: if(is_atom(x), do: x, else: :math.asinh(x))
  defp one("acosh", :infinity), do: :infinity
  defp one("acosh", x), do: if(is_atom(x) or x < 1, do: domain("acosh"), else: :math.acosh(x))
  defp one("atanh", x) when is_atom(x) or x < -1 or x > 1, do: domain("atanh")
  defp one("atanh", x) when x in [1, -1] or x == 1.0 or x == -1.0, do: signed(x, :infinity)
  defp one("atanh", x), do: :math.atanh(x)
  defp one("exp", x), do: if(is_atom(x), do: if(x == :infinity, do: x, else: 0.0), else: finite(:exp, x, :infinity))
  defp one("log1p", :infinity), do: :infinity
  defp one("log1p", x) when is_atom(x) or x < -1, do: domain("log1p")
  defp one("log1p", x) when x == -1, do: :neg_infinity

  # (what 1 + x rounds off: its series for a small x, else made good as Kahan does)
  defp one("log1p", x) when abs(x) < 1.0e-4, do: x - x * x * (1 / 2 - x * (1 / 3 - x * (1 / 4 - x / 5)))

  defp one("log1p", x) do
    u = 1.0 + x
    if u == 1.0, do: x * 1.0, else: :math.log(u) * x / (u - 1.0)
  end

  defp one("expm1", x) when is_atom(x), do: if(x == :infinity, do: x, else: -1.0)

  defp one("expm1", x) when x > 700, do: with(u when is_float(u) <- one("exp", x), do: u - 1.0)
  defp one("expm1", x) when abs(x) <= 0.5, do: (u = :math.exp(x); if(u == 1.0, do: x * 1.0, else: (u - 1.0) * x / :math.log(u)))
  defp one("expm1", x) when x < -700, do: -1.0
  defp one("expm1", x), do: 2 * :math.exp(x / 2) * :math.sinh(x / 2)

  defp one("erf", x), do: if(is_atom(x), do: signed(x, 1.0), else: :math.erf(x))
  defp one("erfc", x), do: if(is_atom(x), do: 1.0 - signed(x, 1.0), else: :math.erfc(x))
  defp one("gamma", :infinity), do: :infinity
  defp one("gamma", :neg_infinity), do: domain("gamma")

  defp one("gamma", x) do
    cond do
      x == 0 -> if(is_float(x) and <<x::float>> != <<0.0::float>>, do: :neg_infinity, else: :infinity)
      x != trunc(x) -> RubyError.raise!("NotImplementedError", "Math.gamma(#{x}): RuBEAM has it for whole numbers only")
      x < 0 -> domain("gamma")
      x > 171 -> :infinity
      true -> Enum.product(1..(trunc(x) - 1)//1) * 1.0
    end
  end

  defp one("frexp", x) when is_atom(x), do: [x, 0]
  defp one("frexp", x) when x == 0, do: [x * 1.0, 0]

  defp one("frexp", x) do
    case <<x * 1.0::float>> do
      # (a subnormal one: brought up first)
      <<_::1, 0::11, _::52>> -> (fn [m, e] -> [m, e - 64] end).(one("frexp", x * 18_446_744_073_709_551_616.0))
      <<s::1, e::11, m::52>> -> (fn <<f::float>> -> [f, e - 1022] end).(<<s::1, 1022::11, m::52>>)
    end
  end

  defp two("atan2", y, x) when is_atom(y) or is_atom(x) do
    # (the angle to a corner, or along an axis)
    unit = fn v -> if(is_atom(v), do: signed(v, 1), else: 0) end

    case {unit.(y), unit.(x)} do
      {0, 1} -> signed(y * 1.0, 0.0)
      {0, -1} -> if(negative?(y), do: -:math.pi(), else: :math.pi())
      {a, b} -> :math.atan2(a, b)
    end
  end

  defp two("atan2", y, x) when y == 0 and x == 0 and not (is_float(x) and <<x::float>> == <<-0.0::float>>), do: y * 1.0
  defp two("atan2", y, x), do: :math.atan2(y, x)

  # (by the larger one: the square of 1e200 is past what a float holds, and that of 1e-170 is 0)
  defp two("hypot", x, y) do
    {x, y} = {abs(x * 1.0), abs(y * 1.0)}
    {big, small} = {max(x, y), min(x, y)}

    cond do
      big == 0 -> 0.0
      big < 1.0e150 and small > 1.0e-150 -> :math.sqrt(x * x + y * y)
      true -> big |> times(:math.sqrt(1 + small / big * (small / big)))
    end
  end

  defp two("ldexp", x, n) when is_atom(x) and is_number(n), do: x
  defp two("ldexp", x, n) when is_number(n), do: scale(x * 1.0, trunc(n))

  # (the exponent is a C int)
  defp int(n) when n in -0x80000000..0x7FFFFFFF, do: n

  defp int(n) do
    why =
      if n in -0x8000000000000000..0x7FFFFFFFFFFFFFFF,
        do: "integer #{n} too #{if n > 0, do: "big", else: "small"} to convert to 'int'",
        else: "bignum too big to convert into 'long'"

    RubyError.raise!("RangeError", why)
  end

  # (in steps that a power of two can be)
  defp scale(x, _) when is_atom(x), do: x
  defp scale(x, n) when n > 1000, do: if(x == 0, do: x, else: x |> times(:math.pow(2, 1000)) |> scale(n - 1000))
  defp scale(x, n) when n < -1000, do: if(x == 0, do: x, else: scale(x * :math.pow(2, -1000), n + 1000))
  defp scale(x, 0), do: x
  defp scale(x, n), do: times(x, :math.pow(2, n))

  defp times(x, y) do
    x * y
  rescue
    ArithmeticError -> signed(x, :infinity)
  end

  defp finite(f, x, over) do
    apply(:math, f, [x])
  rescue
    ArithmeticError -> over
  end

  defp negative?(x), do: x < 0 or (is_float(x) and <<x::float>> == <<-0.0::float>>)

  defp signed(x, v) when x == :neg_infinity or (is_number(x) and x < 0), do: if(v == :infinity, do: :neg_infinity, else: -v)
  defp signed(x, +0.0) when is_float(x), do: if(<<x::float>> == <<-0.0::float>>, do: -0.0, else: 0.0)
  defp signed(_, v), do: v
end
