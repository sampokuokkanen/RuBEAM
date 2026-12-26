# (see redis_client.after.rb: what's read ahead belongs to the connection)
require "rubeam/holder"

class RedisClient
  class RubyConnection
    class BufferedIO
      include RuBEAM::Holder
    end
  end
end
