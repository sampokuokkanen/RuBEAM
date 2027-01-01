# BigDecimal (a C extension in CRuby): arbitrary-precision decimals as a signed
# Integer coefficient times a power of ten, `@c * 10**@e`, normalized so the
# coefficient has no trailing zeros. NaN and the infinities are `@special`.
class BigDecimal < Numeric
  ROUND_MODE = 256
  ROUND_UP = 1
  ROUND_DOWN = 2
  ROUND_HALF_UP = 3
  ROUND_HALF_DOWN = 4
  ROUND_CEILING = 5
  ROUND_FLOOR = 6
  ROUND_HALF_EVEN = 7
  EXCEPTION_ALL = 255
  EXCEPTION_NaN = 2
  EXCEPTION_INFINITY = 1
  EXCEPTION_UNDERFLOW = 4
  EXCEPTION_OVERFLOW = 1
  EXCEPTION_ZERODIVIDE = 16
  SIGN_NaN = 0
  SIGN_POSITIVE_ZERO = 1
  SIGN_NEGATIVE_ZERO = -1
  SIGN_POSITIVE_FINITE = 2
  SIGN_NEGATIVE_FINITE = -2
  SIGN_POSITIVE_INFINITE = 3
  SIGN_NEGATIVE_INFINITE = -3
  BASE = 1_000_000_000
  VERSION = "3.3.1"

  # significant digits kept by an inexact division
  DIV_DIGITS = 32

  attr_reader :__c, :__e, :__special

  def self.__make(c, e, special = nil) = new(c, e, special)

  def initialize(c, e, special)
    if special.nil? && c != 0
      while c % 10 == 0
        c /= 10
        e += 1
      end
    end
    e = 0 if c == 0
    @__c = c
    @__e = e
    @__special = special
  end

  def self.__parse(s, exception = true)
    str = s.strip.delete("_")
    case str
    when "NaN" then return __make(0, 0, :nan)
    when "Infinity", "+Infinity" then return __make(0, 0, :inf)
    when "-Infinity" then return __make(0, 0, :ninf)
    end
    m = /\A([+-]?)(\d*)(?:\.(\d*))?(?:[eEdD]([+-]?\d+))?\z/.match(str)
    if m.nil? || (m[2].empty? && (m[3].nil? || m[3].empty?))
      raise ArgumentError, "invalid value for BigDecimal(): #{s.inspect}" if exception
      return nil
    end
    frac = m[3] || ""
    c = (m[2] + frac).to_i
    c = -c if m[1] == "-"
    __make(c, (m[4] || "0").to_i - frac.length)
  end

  def self.__from(v, prec = 0)
    case v
    when BigDecimal then v
    when Integer then __make(v, 0)
    when Float
      return __make(0, 0, :nan) if v.nan?
      return __make(0, 0, v > 0 ? :inf : :ninf) if v.infinite?
      return __parse(format("%.#{prec}g", v)) if prec > 0
      # (without a precision, the first 16 digits of its text: BigDecimal(0.1 + 0.2) is 0.3)
      d = __parse(v.to_s)
      more = d.__c.abs.to_s.size - 16
      return d if more <= 0
      c = d.__c.abs / 10**more
      __make(d.__c < 0 ? -c : c, d.__e + more)
    when String then __parse(v)
    else
      if v.respond_to?(:numerator) && v.respond_to?(:denominator)
        __make(v.numerator, 0).div(__make(v.denominator, 0), prec > 0 ? prec : DIV_DIGITS)
      else
        raise TypeError, "can't convert #{v.class} into BigDecimal"
      end
    end
  end

  def self.limit(n = nil) = 0
  def self.mode(*) = 0
  def self.double_fig = 16
  def self.save_rounding_mode = yield
  def self.save_exception_mode = yield
  def self.save_limit = yield
  def self._load(s) = __parse(s.split(":").last)

  # --- predicates and parts ---

  def nan? = @__special == :nan
  def infinite? = (@__special == :inf ? 1 : (@__special == :ninf ? -1 : nil))
  def finite? = @__special.nil?
  def zero? = @__special.nil? && @__c == 0
  def nonzero? = zero? ? nil : self
  def positive? = @__special == :inf || (@__special.nil? && @__c > 0)
  def negative? = @__special == :ninf || (@__special.nil? && @__c < 0)

  def sign
    case @__special
    when :nan then SIGN_NaN
    when :inf then SIGN_POSITIVE_INFINITE
    when :ninf then SIGN_NEGATIVE_INFINITE
    else
      @__c == 0 ? SIGN_POSITIVE_ZERO : (@__c > 0 ? SIGN_POSITIVE_FINITE : SIGN_NEGATIVE_FINITE)
    end
  end

  def __digits = @__c == 0 ? 0 : @__c.abs.to_s.length

  # [sign, digits, base, exponent]: sign * 0.digits * 10 ** exponent
  def split
    case @__special
    when :nan then [0, "NaN", 10, 0]
    when :inf then [1, "Infinity", 10, 0]
    when :ninf then [-1, "Infinity", 10, 0]
    else [negative? ? -1 : 1, @__c.abs.to_s.sub(/(?<=.)0+\z/, ""), 10, exponent]
    end
  end

  # the power of ten of `0.xxxx eN`
  def exponent = @__c == 0 ? 0 : __digits + @__e

  def precision
    return 0 if @__c == 0 || !finite?
    @__e >= 0 ? __digits + @__e : [__digits, -@__e].max
  end

  def scale = (@__c == 0 || @__e >= 0) ? 0 : -@__e
  def precision_scale = [precision, scale]
  def n_significant_digits = __digits
  def precs = [__digits, __digits + 9]

  # --- conversions ---

  def to_s(fmt = "")
    return "NaN" if nan?
    return "Infinity" if @__special == :inf
    return "-Infinity" if @__special == :ninf
    fmt = fmt.to_s
    plus = fmt.include?("+") ? "+" : (fmt.include?(" ") ? " " : "")
    group = fmt[/\d+/]&.to_i
    sgn = @__c < 0 ? "-" : plus

    if fmt =~ /F/i
      digits = @__c.abs.to_s
      if @__e >= 0
        int = digits + "0" * @__e
        frac = "0"
      elsif -@__e >= digits.length
        int = "0"
        frac = "0" * (-@__e - digits.length) + digits
      else
        int = digits[0...(digits.length + @__e)]
        frac = digits[(digits.length + @__e)..]
      end
      frac = __group(frac, group) if group && group > 0
      "#{sgn}#{int}.#{frac}"
    else
      return "#{sgn}0.0" if @__c == 0
      digits = @__c.abs.to_s
      digits = __group(digits, group) if group && group > 0
      "#{sgn}0.#{digits}e#{exponent}"
    end
  end

  def __group(s, n) = s.scan(/.{1,#{n}}/).join(" ")

  def inspect = to_s
  def to_digits = to_s("F")
  def to_d = self
  def _dump(_ = nil) = "18:#{to_s}"

  def to_i
    raise FloatDomainError, to_s unless finite?
    @__e >= 0 ? @__c * 10**@__e : (@__c.abs / 10**(-@__e)) * (@__c < 0 ? -1 : 1)
  end

  alias to_int to_i
  alias fix_value to_i

  def to_f
    return Float::NAN if nan?
    return Float::INFINITY if @__special == :inf
    return -Float::INFINITY if @__special == :ninf
    to_s.to_f
  end

  def to_r
    raise FloatDomainError, to_s unless finite?
    @__e >= 0 ? Rational(@__c * 10**@__e, 1) : Rational(@__c, 10**(-@__e))
  end

  def hash = [@__c, @__e, @__special].hash

  def coerce(other) = [BigDecimal.__from(other), self]

  # --- comparison ---

  def <=>(other)
    o = __coerce_cmp(other)
    return nil if o.nil? || nan? || o.nan?
    return 0 if @__special && @__special == o.__special
    return 1 if @__special == :inf || o.__special == :ninf
    return -1 if @__special == :ninf || o.__special == :inf
    e = [@__e, o.__e].min
    (@__c * 10**(@__e - e)) <=> (o.__c * 10**(o.__e - e))
  end

  def __coerce_cmp(other)
    case other
    when BigDecimal then other
    when Integer, Float then BigDecimal.__from(other)
    else
      other.respond_to?(:numerator) ? BigDecimal.__from(other) : nil
    end
  end

  def ==(other)
    r = (self <=> other)
    !r.nil? && r == 0
  end

  alias === ==
  alias eql? ==

  def <(o) = __cmp!(o) < 0
  def <=(o) = __cmp!(o) <= 0
  def >(o) = __cmp!(o) > 0
  def >=(o) = __cmp!(o) >= 0

  def __cmp!(o)
    r = (self <=> o)
    raise ArgumentError, "comparison of BigDecimal with #{o.inspect} failed: comparator returned nil" if r.nil?
    r
  end

  # --- arithmetic ---

  def -@ = BigDecimal.__make(-@__c, @__e, { inf: :ninf, ninf: :inf }.fetch(@__special, @__special))
  def +@ = self
  def abs = (negative? ? -self : self)

  def +(other)
    o = BigDecimal.__from(other)
    return __special_add(o) if @__special || o.__special
    e = [@__e, o.__e].min
    BigDecimal.__make(@__c * 10**(@__e - e) + o.__c * 10**(o.__e - e), e)
  end

  def __special_add(o)
    return BigDecimal.__make(0, 0, :nan) if nan? || o.nan?
    if @__special && o.__special && @__special != o.__special
      return BigDecimal.__make(0, 0, :nan)
    end
    @__special ? self : o
  end

  def add(o, prec) = prec.to_i > 0 ? (self + o).__round_sig(prec) : self + o
  def sub(o, prec) = prec.to_i > 0 ? (self - o).__round_sig(prec) : self - o
  def mult(o, prec) = prec.to_i > 0 ? (self * o).__round_sig(prec) : self * o

  def -(other) = self + -BigDecimal.__from(other)

  def *(other)
    o = BigDecimal.__from(other)
    if @__special || o.__special
      return BigDecimal.__make(0, 0, :nan) if nan? || o.nan? || zero? || o.zero?
      return BigDecimal.__make(0, 0, (negative? ^ o.negative?) ? :ninf : :inf)
    end
    BigDecimal.__make(@__c * o.__c, @__e + o.__e)
  end

  def /(other) = div(other, 0)
  alias quo /

  # div(o): the floored integer quotient; div(o, digits): a quotient to that many
  # significant digits (0: as many as needed, up to DIV_DIGITS)
  def div(other, digits = nil)
    o = BigDecimal.__from(other)

    if digits.nil?
      raise ZeroDivisionError, "divided by 0" if o.zero?
      raise FloatDomainError, "Computation results in 'NaN' (Not a Number)" if nan? || o.nan?
      return (self / o).floor
    end

    return BigDecimal.__make(0, 0, :nan) if nan? || o.nan?
    if o.zero?
      raise ZeroDivisionError, "divided by 0" if zero?
      return BigDecimal.__make(0, 0, negative? ? :ninf : :inf)
    end
    return BigDecimal.__make(0, 0, (negative? ^ o.negative?) ? :ninf : :inf) if @__special
    return BigDecimal.__make(0, 0) if o.__special

    sig = digits.to_i > 0 ? digits.to_i : DIV_DIGITS
    # scale the dividend so the integer quotient has sig+1 digits, then round
    shift = sig + 1 + o.__digits - __digits
    shift = 0 if shift < 0
    num = @__c * 10**shift
    q, r = num.abs.divmod(o.__c.abs)
    neg = (@__c < 0) ^ (o.__c < 0)
    e = @__e - shift - o.__e
    if r == 0
      res = BigDecimal.__make(neg ? -q : q, e)
      return res if res.__digits <= sig
    end
    BigDecimal.__make(neg ? -q : q, e).__round_sig(sig)
  end

  def %(other)
    o = BigDecimal.__from(other)
    self - o * (self / o).floor
  end

  alias modulo %

  def divmod(other)
    o = BigDecimal.__from(other)
    q = (self / o).floor
    [BigDecimal.__make(q, 0), self - o * q]
  end

  def remainder(other)
    o = BigDecimal.__from(other)
    self - o * (self / o).truncate
  end

  def **(n)
    if n.is_a?(Integer)
      return BigDecimal.__make(1, 0) if n == 0
      return BigDecimal.__make(@__c**n, @__e * n) if n > 0
      return BigDecimal.__make(1, 0).div(BigDecimal.__make(@__c**(-n), @__e * -n), DIV_DIGITS)
    end
    BigDecimal.__from(to_f**n.to_f)
  end

  alias power **

  def sqrt(n = 16)
    raise FloatDomainError, "sqrt of negative value" if negative?
    return self if zero? || !finite?
    digits = [n.to_i, 16].max + 2
    c = @__c
    e = @__e
    # make the exponent even and the coefficient long enough
    if e.odd?
      c *= 10
      e -= 1
    end
    pad = [2 * digits - c.to_s.length, 0].max
    pad += 1 if pad.odd?
    c *= 10**pad
    e -= pad
    BigDecimal.__make(Integer.sqrt(c), e / 2).__round_sig(n.to_i > 0 ? n.to_i : 16, ROUND_DOWN)
  end

  # --- rounding ---

  def __mode(mode)
    case mode
    when nil then ROUND_HALF_UP
    when Integer then mode
    when :up then ROUND_UP
    when :down, :truncate then ROUND_DOWN
    when :half_up, :default then ROUND_HALF_UP
    when :half_down then ROUND_HALF_DOWN
    when :half_even, :banker then ROUND_HALF_EVEN
    when :ceiling, :ceil then ROUND_CEILING
    when :floor then ROUND_FLOOR
    when Hash
      h = mode[:half]
      h.nil? ? ROUND_HALF_UP : __mode(:"half_#{h}")
    else
      raise ArgumentError, "invalid rounding mode"
    end
  end

  # keep `n` digits after the decimal point
  def __round_at(n, mode)
    return self if !finite? || @__e >= -n
    drop = -n - @__e
    p = 10**drop
    q, r = @__c.abs.divmod(p)
    neg = @__c < 0
    half = r * 2 <=> p
    up =
      case mode
      when ROUND_UP then r > 0
      when ROUND_DOWN then false
      when ROUND_HALF_UP then half >= 0
      when ROUND_HALF_DOWN then half > 0
      when ROUND_HALF_EVEN then half > 0 || (half == 0 && q.odd?)
      when ROUND_CEILING then r > 0 && !neg
      when ROUND_FLOOR then r > 0 && neg
      else half >= 0
      end
    q += 1 if up
    BigDecimal.__make(neg ? -q : q, -n)
  end

  def __round_sig(sig, mode = ROUND_HALF_UP)
    return self if @__c == 0 || __digits <= sig
    __round_at(sig - exponent, mode)
  end

  def round(n = nil, mode = nil)
    if n.is_a?(Hash)
      mode = n
      n = nil
    end
    raise FloatDomainError, to_s if !finite? && n.nil?
    r = __round_at(n || 0, __mode(mode))
    n.nil? || (n == 0 && mode.nil?) ? r.to_i : r
  end

  def truncate(n = nil)
    r = __round_at(n || 0, ROUND_DOWN)
    n.nil? ? r.to_i : r
  end

  def floor(n = nil)
    r = __round_at(n || 0, ROUND_FLOOR)
    n.nil? ? r.to_i : r
  end

  def ceil(n = nil)
    r = __round_at(n || 0, ROUND_CEILING)
    n.nil? ? r.to_i : r
  end

  def fix = BigDecimal.__make(truncate, 0)
  def frac = self - fix
  def integer? = false
  def real? = true
  def clone = self
  def dup = self
end

module Kernel
  def BigDecimal(v, prec = 0, exception: true)
    if v.is_a?(String)
      BigDecimal.__parse(v, exception)
    elsif v.is_a?(Float) && prec == 0 && exception
      BigDecimal.__from(v)
    else
      BigDecimal.__from(v, prec)
    end
  end
end
