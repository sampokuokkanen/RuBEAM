# RuBEAM: Sentry.init includes this in the clients' middleware at run time, when classes are compiled
# already: included here. As in the gem, it does nothing without a Sentry, with one that has :redis off,
# or in a program that has redis-client but not redis
RedisClient::Middlewares.include(Sentry::Redis::GlobalRedisInstrumentation) if defined?(RedisClient::Middlewares)

module Sentry
  class Redis
    alias_method :__instrument, :instrument

    def instrument(&block)
      return yield unless defined?(::Redis::Client) && Sentry.initialized? && Sentry.configuration.enabled_patches.include?(:redis)
      __instrument(&block)
    end
  end
end
