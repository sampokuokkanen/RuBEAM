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
# no type is registered or taken away, 1,000 headers at a time (a client can send any).
module Mime
  class Type
    class << self
      alias_method :__rails_parse, :parse

      def parse(accept_header)
        version = @__types_version || 0
        found = __native__(:Memo, :get_few, :accept_header, version, accept_header)
        return found unless found == :__missing__

        # (a copy of its own: the text is a piece of the request it came in, which would be kept whole)
        own = __native__(:Memo, :own, accept_header)
        __native__(:Memo, :put_few, :accept_header, version, own, __rails_parse(own), 1_000)
      end

      def __types_changed = @__types_version = rand(1 << 62) # :nodoc:
    end

    # (the first callback, so the others see the new types. What a request worked out before this is kept under the old
    # version, which never comes back)
    on_change { Mime::Type.__types_changed }
  end
end
