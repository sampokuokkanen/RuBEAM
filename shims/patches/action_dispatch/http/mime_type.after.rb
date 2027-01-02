# RuBEAM: LookupContext#formats= validates every format per render, usually
# all of them (35 Set#include? calls, 14 us); the native checks them in one pass.
module Mime
  class Mimes
    def valid_symbols?(symbols) # :nodoc:
      symbols.is_a?(Array) ? __native__(:View, :all_in, symbols, @symbols) : symbols.all? { |s| @symbols_set.include?(s) }
    end
  end
end

# RuBEAM: an Accept header is taken apart for each request, and few are different ones. What it gave is kept, as long as
# no type is registered or taken away, for 1,000 headers (a client can send any).
module Mime
  class Type
    class << self
      alias_method :__rails_parse, :parse
      alias_method :__rails_register, :register
      alias_method :__rails_unregister, :unregister

      def parse(accept_header)
        version = @__types_version || 0
        found = __native__(:Memo, :get_few, :accept_header, version, accept_header)
        return found unless found == :__missing__

        __native__(:Memo, :put_few, :accept_header, version, accept_header, __rails_parse(accept_header), 1_000)
      end

      def register(...)
        @__types_version = (@__types_version || 0) + 1
        __rails_register(...)
      end

      def unregister(symbol)
        @__types_version = (@__types_version || 0) + 1
        __rails_unregister(symbol)
      end
    end
  end
end
