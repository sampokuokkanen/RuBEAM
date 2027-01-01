# RuBEAM: a provider's protocol is without its batches: `batches:` makes a class of the two while the
# program runs. Asking for a batch raises RubyLLM's own error, that the provider doesn't support them.
module RubyLLM
  class Provider
    class << self
      def protocol(name, protocol_class, batches: nil)
        @default_protocol = name.to_sym if protocols.empty?
        protocols[name.to_sym] = protocol_class
      end
    end
  end
end
