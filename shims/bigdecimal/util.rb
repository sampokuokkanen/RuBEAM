# bigdecimal/util: #to_d on the numeric types and String.
require "bigdecimal"

class Integer
  def to_d = BigDecimal(self)
end

class Float
  def to_d(precision = 0) = BigDecimal(self, precision)
end

class String
  def to_d = BigDecimal.__parse(self, false) || BigDecimal(0)
end

class Rational
  def to_d(precision) = BigDecimal(self, precision)
end

class NilClass
  def to_d = BigDecimal(0)
end
