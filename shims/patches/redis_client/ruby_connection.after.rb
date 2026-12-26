# (see redis_client.after.rb)
require "rubeam/holder"

class RedisClient
  class RubyConnection
    include RuBEAM::Holder
  end
end
