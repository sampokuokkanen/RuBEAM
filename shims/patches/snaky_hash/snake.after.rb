# RuBEAM: Snake is a Module subclass whose instances make a module each as they're included
# (define_method in Module.new), and methods are compiled with the program. The two that the
# gem makes, as modules of their own (string_keyed.rb and symbol_keyed.rb include them).
module SnakyHash
  module Conversions
    def convert_value(val, duping = false)
      case val
      when self.class
        val.dup
      when ::Hash
        val = val.dup if duping
        self.class.new(val)
      when ::Array
        val.collect { |e| convert_value(e) }
      else
        val
      end
    end

    def underscore_string(str)
      str.to_s.strip.
        tr(" ", "_").
        gsub("::", "/").
        gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').
        gsub(/([a-z\d])([A-Z])/, '\1_\2').
        tr("-", "_").
        squeeze("_").
        downcase
    end
  end

  module StringKeys
    include Conversions

    def convert_key(key) = key.respond_to?(:to_sym) ? underscore_string(key.to_s) : key
  end

  module SymbolKeys
    include Conversions

    def convert_key(key) = key.respond_to?(:to_sym) ? underscore_string(key.to_s).to_sym : key
  end
end
