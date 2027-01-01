# RuBEAM: the middleware's block sets the strategy of a provider's settings when the stack is built, which
# every request reads: one object, published. And `options.delete(:strategy_class)` changes the hash that's
# in args too: a copy here, so it's taken out of both
require "rubeam/holder"

module Devise
  module OmniAuth
    class Config
      include RuBEAM::Holder

      def initialize(provider, args)
        given           = args.last.is_a?(Hash) ? args.last : {}
        @strategy_class = given[:strategy_class]
        @options        = given.except(:strategy_class)
        @args           = args.last.is_a?(Hash) ? [*args[0..-2], @options] : args
        @provider       = provider
        @strategy       = nil
        @strategy_name  = @options[:name] || @provider
        __native__(:Holder, :publish, self)
      end

      def strategy=(strategy)
        @strategy = strategy
        __native__(:Holder, :publish, self)
      end
    end
  end
end
