# RuBEAM: the classes RedisClient::Decorator.create(CompatMethods) would make
class Sidekiq::RedisClientAdapter
  class CompatPipeline < RedisClient::Decorator::Pipeline
    include CompatMethods
  end

  class CompatClient < RedisClient::Decorator::Client
    include CompatMethods
    Pipeline = CompatPipeline
  end
end
