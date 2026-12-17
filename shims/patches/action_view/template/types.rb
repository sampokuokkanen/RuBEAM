# frozen_string_literal: true

# Corundum: actionview's template/types.rb (MIT). Rails replaces the constant
# `Types` by Action Dispatch's `Mime` at boot; constants don't change here, so
# `Types` asks whichever implementation was set.
module ActionView
  class Template # :nodoc:
    class SimpleType # :nodoc:
      SYMBOLS = [ :html, :text, :js, :css, :xml, :json ].freeze

      def self.symbols = SYMBOLS

      def self.[](type)
        type.is_a?(SimpleType) ? type : new(type)
      end

      def self.valid_symbols?(symbols) # :nodoc
        symbols.all? { |s| SYMBOLS.include?(s) }
      end

      attr_reader :symbol

      def initialize(symbol)
        @symbol = symbol.to_sym
      end

      def to_s = @symbol.to_s
      def to_str = @symbol.to_s
      def ref = @symbol
      def to_sym = @symbol

      def ==(type)
        @symbol == type.to_sym unless type.blank?
      end
    end

    class Types # :nodoc:
      class << self
        attr_accessor :implementation

        def [](type) = (implementation || SimpleType)[type]
        def symbols = (implementation || SimpleType).symbols
        def valid_symbols?(symbols) = (implementation || SimpleType).valid_symbols?(symbols)
      end
    end
  end
end
