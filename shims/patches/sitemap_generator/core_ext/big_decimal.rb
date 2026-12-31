# RuBEAM: without how it's written as YAML, which objects aren't here
# frozen_string_literal: true

require 'bigdecimal'

# Define our own class rather than modify the global class
module SitemapGenerator
  # Scoped BigDecimal wrapper that serializes to YAML without scientific notation.
  # Defined here rather than reopening the global BigDecimal class.
  class BigDecimal
    def initialize(num)
      @value = BigDecimal(num)
    end

    def *(other)
      other * @value
    end

    def /(other)
      other.is_a?(SitemapGenerator::BigDecimal) ? @value / other.instance_variable_get(:@value) : @value / other
    end

    def to_d
      self
    end

    DEFAULT_STRING_FORMAT = 'F'
    def to_s(format = DEFAULT_STRING_FORMAT)
      @value.to_s(format)
    end
  end
end
