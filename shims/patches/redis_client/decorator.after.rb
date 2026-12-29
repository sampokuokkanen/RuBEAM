# RuBEAM: `X = RedisClient::Decorator.create(Commands)` makes two classes while the program
# runs. Whoever calls it has them written out in a patch (see sidekiq/redis_client_adapter).
class RedisClient
  module Decorator
    def self.create(commands_mixin) = commands_mixin
  end
end
