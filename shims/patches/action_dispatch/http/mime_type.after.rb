# Corundum: LookupContext#formats= validates every format per render, usually
# all of them (35 Set#include? calls, 14 us); the native checks them in one pass.
module Mime
  class Mimes
    def valid_symbols?(symbols) # :nodoc:
      symbols.is_a?(Array) ? __native__(:View, :all_in, symbols, @symbols) : symbols.all? { |s| @symbols_set.include?(s) }
    end
  end
end
