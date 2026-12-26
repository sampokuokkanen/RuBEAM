# The Redis cache store on a small Redis server of its own (over TCPServer), and the
# connection_pool gem: connections are shared by threads, and by requests.
require "active_support"
require "active_support/cache"
require "active_support/notifications"
require "concurrent/map"
require "socket"

# Just the commands the store sends
class TinyRedis
  attr_reader :port

  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.addr[1]
    @data = Concurrent::Map.new
    @seen = Concurrent::Map.new
  end

  def connections = @seen.keys.size

  def run
    n = 0
    while (socket = @server.accept)
      @seen[n += 1] = true
      Thread.new(socket) { |s| serve(s) }
    end
  end

  def serve(socket)
    while (head = socket.gets("\r\n"))
      args = Array.new(head[1..].to_i) do
        size = socket.gets("\r\n")[1..].to_i
        socket.read(size + 2)[0, size].force_encoding("UTF-8")
      end
      socket.write(reply(args.shift.upcase, args))
    end
  end

  def get(key)
    value, till = @data[key]
    value if value && (till.nil? || till > now)
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  def bulk(s) = s ? "$#{s.bytesize}\r\n#{s}\r\n" : "$-1\r\n"
  def list(items) = "*#{items.size}\r\n#{items.join}"

  # (a value is compressed data, or anything)
  def option(args, name) = args.index { |a| a.valid_encoding? && a.upcase == name }

  def reply(command, args)
    case command
    when "PING" then "+PONG\r\n"
    when "GET" then bulk(get(args[0]))
    when "MGET" then list(args.map { |k| bulk(get(k)) })
    when "EXISTS" then ":#{args.count { |k| get(k) }}\r\n"
    when "SET"
      return "$-1\r\n" if option(args, "NX") && get(args[0])
      at = option(args, "PX")
      @data[args[0]] = [args[1], at && now + args[at + 1].to_i / 1000.0]
      "+OK\r\n"
    when "INCRBY"
      value = get(args[0]).to_i + args[1].to_i
      @data[args[0]] = [value.to_s, nil]
      ":#{value}\r\n"
    when "DEL", "UNLINK"
      there = args.select { |k| get(k) }
      args.each { |k| @data.delete(k) }
      ":#{there.size}\r\n"
    when "SCAN"
      pattern = args[option(args, "MATCH") + 1]
      list([bulk("0"), list(@data.keys.select { |k| File.fnmatch(pattern, k) }.sort.map { |k| bulk(k) })])
    when "BOOM" then "-ERR no such thing\r\n"
    else "-ERR unknown command '#{command}'\r\n"
    end
  end
end

redis = TinyRedis.new
Thread.new { redis.run }

# (by its name, as `config.cache_store` does: Rails requires the file)
cache = ActiveSupport::Cache.lookup_store(:redis_cache_store, url: "redis://127.0.0.1:#{redis.port}", namespace: "t", timeout: 10, pool: { size: 3 })
p cache.write("a", 1), cache.read("a"), cache.read("nope"), cache.exist?("a"), cache.delete("a"), cache.read("a")
p cache.fetch("f") { { name: "é", list: [1, :two, 3.0] } }, cache.fetch("f") { :other }
cache.write_multi({ "x" => 1, "y" => "two" })
p cache.read_multi("x", "y", "z")
p cache.fetch_multi("x", "q") { |k| k * 2 }
p cache.increment("n"), cache.increment("n", 5), cache.decrement("n"), cache.read("n", raw: true)
p cache.write("e", "v", expires_in: 0.2), cache.read("e")
sleep 0.4
p cache.read("e")
cache.write("big", "x" * 100_000)
p cache.read("big").size
p cache.write("u", "1", unless_exist: true), cache.write("u", "2", unless_exist: true), cache.read("u")
cache.write("t1", 1)
cache.delete_matched("t*")
p cache.read("t1"), cache.read("x")

# One connection so far, though each thread is a process; three at the most
p redis.connections
p 6.times.map { |i| Thread.new { cache.write("k#{i}", i); cache.read("k#{i}") } }.map(&:value)
p redis.connections <= 3
begin
  cache.redis.call("BOOM")
rescue RedisClient::CommandError => e
  puts e.message.sub(/ \(redis:.*/, "")
end
p cache.redis.call("PING"), cache.redis.pipelined { |c| c.call("SET", "s", 1); c.call("GET", "s") }

down = ActiveSupport::Cache::RedisCacheStore.new(url: "redis://127.0.0.1:1", reconnect_attempts: 0,
  error_handler: ->(method:, returning:, exception:) { p [method, returning, exception.class] })
p down.read("a"), down.write("a", 1), down.fetch("a") { 5 }

# The connection_pool gem by itself
class Conn
  attr_reader :id, :uses
  def initialize(id) = (@id = id; @uses = 0)
  def use = @uses += 1
end
pool = ConnectionPool.new(size: 2, timeout: 0.3) { Conn.new(1) }
p pool.size, pool.available, pool.idle
p pool.with { |c| c.use; c.use }, pool.with { |c| c.use }, pool.available, pool.idle
p pool.with { |c| pool.with { |d| d.id + c.id } }
begin
  pool.with { |c| raise "x" }
rescue => e
  p e.message
end
p pool.with { |c| c.uses }
begin
  pool.checkin
rescue => e
  puts "#{e.class}: #{e.message}"
end
one = ConnectionPool.new(size: 1, timeout: 0.2) { Conn.new(7) }
t = Thread.new { one.with { |c| sleep 1; c.use } }
sleep 0.3
begin
  one.with { |c| p c }
rescue ConnectionPool::TimeoutError => e
  puts "#{e.class}: #{e.message}", e.is_a?(Timeout::Error)
end
t.join
p one.with { |c| c.uses }
p one.with { |c| one.discard_current_connection { |d| p [:gone, d.uses] }; 1 }
p one.with { |c| c.uses }, one.available, one.idle
one.reap(idle_seconds: 100) { |c| p [:old, c.id] }
p one.idle
one.reap(idle_seconds: 0) { |c| p [:old, c.id] }
p one.idle, one.with { |c| c.id }
one.shutdown { |c| p [:down, c.id] }
begin
  one.with { |c| p c }
rescue ConnectionPool::PoolShuttingDownError => e
  puts "#{e.class}: #{e.message}"
end
begin
  ConnectionPool.new(size: 1) { raise "no server" }.with { }
rescue => e
  p e.message
end
w = ConnectionPool::Wrapper.new(size: 1) { Conn.new(9) }
p w.id, w.use, w.uses, w.with { |c| c.uses }
p pool.checkout.id, pool.checkin
