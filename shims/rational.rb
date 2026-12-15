# Rational (core), for Corundum: an exact fraction kept in lowest terms with
# a positive denominator. Plain Ruby on Integer arithmetic; Integer and Float
# operands meet it through coerce, as in CRuby.
class Rational < Numeric
  attr_reader :numerator, :denominator

  def initialize(num, den)
    @numerator = num
    @denominator = den
  end

  def self.__new(num, den)
    raise ZeroDivisionError, "divided by 0" if den == 0
    if den < 0
      num = -num
      den = -den
    end
    g = num.gcd(den)
    g = 1 if g == 0
    new(num / g, den / g)
  end

  # Rational(a, b): Integers, Rationals, Floats (exactly) or Strings ("1/3", "0.75")
  def self.__convert(a, b = 1)
    a = __from(a)
    b = __from(b)
    q = a / b
    q.is_a?(Rational) ? q : __new(q, 1)
  end

  def self.__from(x)
    case x
    when Rational then x
    when Integer then __new(x, 1)
    when Float then x.to_r
    when String then x.to_r
    when nil then raise TypeError, "can't convert nil into Rational"
    else
      x.respond_to?(:to_r) ? x.to_r : raise(TypeError, "can't convert #{x.class} into Rational")
    end
  end

  def integer? = false
  def zero? = @numerator == 0
  def positive? = @numerator > 0
  def negative? = @numerator < 0
  def finite? = true
  def infinite? = nil

  def +(o)
    case o
    when Rational then Rational.__new(@numerator * o.denominator + o.numerator * @denominator, @denominator * o.denominator)
    when Integer then Rational.__new(@numerator + o * @denominator, @denominator)
    when Float then to_f + o
    else a, b = o.coerce(self); a + b
    end
  end

  def -(o)
    case o
    when Rational then Rational.__new(@numerator * o.denominator - o.numerator * @denominator, @denominator * o.denominator)
    when Integer then Rational.__new(@numerator - o * @denominator, @denominator)
    when Float then to_f - o
    else a, b = o.coerce(self); a - b
    end
  end

  def *(o)
    case o
    when Rational then Rational.__new(@numerator * o.numerator, @denominator * o.denominator)
    when Integer then Rational.__new(@numerator * o, @denominator)
    when Float then to_f * o
    else a, b = o.coerce(self); a * b
    end
  end

  def /(o)
    case o
    when Rational
      raise ZeroDivisionError, "divided by 0" if o.numerator == 0
      Rational.__new(@numerator * o.denominator, @denominator * o.numerator)
    when Integer
      raise ZeroDivisionError, "divided by 0" if o == 0
      Rational.__new(@numerator, @denominator * o)
    when Float then to_f / o
    else a, b = o.coerce(self); a / b
    end
  end

  def quo(o) = self / o
  def fdiv(o) = to_f / o

  def **(o)
    if o.is_a?(Integer)
      o >= 0 ? Rational.__new(@numerator**o, @denominator**o) : Rational.__new(@denominator**-o, @numerator**-o)
    else
      to_f**o
    end
  end

  def -@ = Rational.__new(-@numerator, @denominator)
  def +@ = self
  def abs = @numerator < 0 ? -self : self
  def magnitude = abs

  def <=>(o)
    case o
    when Rational, Integer
      r = Rational.__from(o)
      (@numerator * r.denominator) <=> (r.numerator * @denominator)
    when Float then to_f <=> o
    end
  end

  def ==(o)
    case o
    when Rational then @numerator == o.numerator && @denominator == o.denominator
    when Integer then @denominator == 1 && @numerator == o
    when Float then to_f == o
    else false
    end
  end

  def eql?(o) = o.is_a?(Rational) && self == o
  def hash = [@numerator, @denominator].hash

  def coerce(o)
    case o
    when Integer then [Rational.__new(o, 1), self]
    when Float then [o, to_f]
    when Rational then [o, self]
    else raise TypeError, "#{o.class} can't be coerced into Rational"
    end
  end

  def divmod(o)
    q = (self / o).floor
    [q, self - o * q]
  end

  def %(o) = self - o * (self / o).floor
  def modulo(o) = self % o
  def div(o) = (self / o).floor
  def remainder(o) = self - o * (self / o).truncate

  def to_i = @numerator.abs / @denominator * (@numerator < 0 ? -1 : 1)
  def truncate(digits = nil) = digits ? __round_with(digits) { |r| r.to_i } : to_i
  def to_f = @numerator.fdiv(@denominator)
  def to_r = self
  def rationalize(_eps = nil) = self

  def floor(digits = nil) = digits ? __round_with(digits) { |r| r.floor } : @numerator.div(@denominator)
  def ceil(digits = nil) = digits ? __round_with(digits) { |r| r.ceil } : -(-@numerator).div(@denominator)

  # half away from zero (CRuby's default)
  def round(digits = nil, half: :up)
    return __round_with(digits) { |r| r.round(half: half) } if digits
    n2 = @numerator * 2 + @denominator
    d2 = @denominator * 2
    if @numerator < 0
      -(-self).round(half: half)
    else
      q = n2.div(d2)
      if half == :even && n2 % d2 == 0 && q.odd?
        q - 1
      elsif half == :down && n2 % d2 == 0
        q - 1
      else
        q
      end
    end
  end

  def __round_with(digits)
    s = 10**digits.abs
    if digits > 0
      Rational.__new(yield(self * s), s)
    else
      yield(self / s) * s
    end
  end

  # the simplest rational in [a, b], 0 <= a < b
  def self.__simplest(a, b)
    c = a.ceil
    if c < b || (c == b && c == a)
      __new(c, 1)
    else
      k = c - 1
      t = __simplest(__new(1, 1) / (b - k), __new(1, 1) / (a - k))
      __new(k * t.numerator + t.denominator, t.numerator)
    end
  end

  def to_s = "#{@numerator}/#{@denominator}"
  def inspect = "(#{self})"
end

class Integer
  def to_r = Rational.__new(self, 1)
  def rationalize(_eps = nil) = to_r
  def numerator = self
  def denominator = 1
  def quo(o) = o.is_a?(Float) ? fdiv(o) : Rational.__new(self, 1) / o
end

class Float
  # exact: doubling a Float is exact, so it reaches an integer in at most 1074 steps
  def to_r
    raise FloatDomainError, to_s if nan? || infinite?
    f = self
    n = 0
    until f == f.floor
      f *= 2
      n += 1
    end
    Rational.__new(f.to_i, 2**n)
  end

  # CRuby's algorithm: the simplest rational between the halfway points to
  # the neighbouring floats (or within eps)
  def rationalize(eps = nil)
    r = to_r
    return r if r.numerator == 0
    if eps
      e = Rational.__from(eps).abs
      a, b = r - e, r + e
    else
      # value = m * 2**exp with a 53-bit m: half an ulp is 2**(exp - 54)
      exp = r.numerator.abs.bit_length - r.denominator.bit_length + 1
      half = Rational.__new(1, 1) * (exp - 54 >= 0 ? 2**(exp - 54) : Rational.__new(1, 2**(54 - exp)))
      a, b = r - half, r + half
    end
    return r if a == b
    neg = r.negative?
    a, b = -b, -a if neg
    res = Rational.__simplest(a, b)
    neg ? -res : res
  end

  def numerator = to_r.numerator
  def denominator = to_r.denominator
end

class String
  def to_r
    s = strip
    m = s.match(/\A([+-]?\d[\d_]*)(?:\.(\d[\d_]*))?(?:[eE]([+-]?\d+))?(?:\/(\d[\d_]*))?/)
    return Rational.__new(0, 1) if m.nil?
    int = m[1].delete("_")
    frac = (m[2] || "").delete("_")
    r = Rational.__new((int + frac).to_i, 10**frac.length)
    r = r.abs * -1 if int.start_with?("-") && r.positive?
    r *= Rational.__new(10, 1)**m[3].to_i if m[3]
    r /= m[4].delete("_").to_i if m[4]
    r
  end
end

def Rational(a, b = 1) = Rational.__convert(a, b)
