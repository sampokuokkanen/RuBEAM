# One Redis object is used by every request, each a process of its own, and in Ruby
# a monitor lets one thread at a time at its only connection. Here that connection
# waits in a pool of one: whoever uses the object has it alone, and it stays open.
class Redis
  alias __initialize initialize

  def initialize(options = {})
    __initialize(options)
    opts = @options
    inherit = @inherit_socket
    @pool = ConnectionPool.new(size: 1, timeout: 1_000_000) do
      client = initialize_client(opts)
      client.inherit_socket! if inherit
      client
    end
  end

  def connected? = @pool.with { |client| client.connected? } || @subscription_client&.connected?

  def close
    @pool.with { |client| client.close }
    @subscription_client&.close
  end
  alias disconnect! close

  def _client
    raise NotImplementedError, "a Redis object's client belongs to one request at a time under RuBEAM: call the Redis object's own methods (`redis.call(…)`)"
  end

  private

  def synchronize
    @pool.with { |client| yield client }
  end
end
