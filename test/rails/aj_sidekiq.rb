# Sidekiq's client: what a program enqueues, by Sidekiq::Job, Active Job's adapter and
# transactional pushes, as it is in Redis. The server is a small one of its own (over
# TCPServer), with just the commands the client sends.
require "active_record"
require "active_job"
require "active_support/current_attributes"
require "logger"
require "socket"
require "concurrent/map"
require "sidekiq"
require "active_job/queue_adapters/sidekiq_adapter"
require "sidekiq/middleware/current_attributes"
require "sidekiq/middleware/i18n"

class TinyRedis
  attr_reader :port

  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.addr[1]
    @data = Concurrent::Map.new
    @lock = Mutex.new
  end

  def run
    while (socket = @server.accept)
      Thread.new(socket) { |s| serve(s) }
    end
  end

  def serve(socket)
    db = "0"
    while (head = socket.gets("\r\n"))
      args = Array.new(head[1..].to_i) do
        size = socket.gets("\r\n")[1..].to_i
        socket.read(size + 2)[0, size].force_encoding("UTF-8")
      end
      command = args.shift.upcase
      db = args[0] if command == "SELECT"
      socket.write(@lock.synchronize { reply(command, args, db) })
    end
  end

  def bulk(s) = "$#{s.bytesize}\r\n#{s}\r\n"
  def list(items) = "*#{items.size}\r\n#{items.join}"
  def get(key) = @data[key] || []

  def reply(command, args, db)
    key = "#{db}/#{args[0]}"
    case command
    when "HELLO" then "%0\r\n"
    when "SELECT", "CLIENT" then "+OK\r\n"
    when "PING" then "+PONG\r\n"
    when "FLUSHDB"
      @data.keys.each { |k| @data.delete(k) if k.start_with?("#{db}/") }
      "+OK\r\n"
    when "SADD" then count(key, get(key) | args[1..])
    when "LPUSH" then count(key, args[1..].reverse + get(key))
    when "ZADD" then count(key, (get(key) + args[1..].each_slice(2).to_a).sort_by { |score, _| score.to_f })
    when "SCARD", "LLEN", "ZCARD" then ":#{get(key).size}\r\n"
    when "SMEMBERS", "LRANGE" then list(get(key).map { |v| bulk(v) })
    when "ZRANGE"
      list(get(key).map { |score, v| args.last == "withscores" ? list([bulk(v), ",#{score}\r\n"]) : bulk(v) })
    else "-ERR unknown command '#{command}'\r\n"
    end
  end

  def count(key, items)
    @data[key] = items
    ":#{items.size}\r\n"
  end
end
REDIS = TinyRedis.new
Thread.new { REDIS.run }
def url(db) = "redis://127.0.0.1:#{REDIS.port}/#{db}"

ActiveJob::Base.logger = Logger.new(nil)
ActiveRecord::Base.logger = nil
I18n.available_locales = %i[en fi]
Sidekiq.configure_client do |c|
  c.logger = nil
  c.redis = {url: url(5), size: 3}
end
Sidekiq.configure_server { |c| raise "not a server" }

# what's in Redis, but for ids and times
def shown(json)
  h = JSON.parse(json)
  h["jid"] = h["jid"].size
  h["created_at"] = h["created_at"].class.name
  h["enqueued_at"] = h["enqueued_at"].class.name if h.key?("enqueued_at")
  if (a = h["args"][0]).is_a?(Hash) && a.key?("job_id")
    a["job_id"] = a["job_id"].size
    a["enqueued_at"] = a["enqueued_at"].class.name
    a["scheduled_at"] = a["scheduled_at"].class.name
    h["args"] = [a]
  end
  h
end
def queue(name) = Sidekiq.redis { |c| c.lrange("queue:#{name}", 0, -1) }.map { |j| shown(j) }
def t(l) = puts("#{l}: #{begin; yield.inspect; rescue => e; "#{e.class}: #{e.message.lines.first.strip}"; end}")

class Plain
  include Sidekiq::Job
  def perform(*) = nil
end
class Low
  include Sidekiq::Job
  sidekiq_options queue: "low", retry: 3, tags: ["a", "b"]
  sidekiq_retry_in { |count, _| 10 * count }
end
class Under < Low
  sidekiq_options retry: false
  def perform(x, y = 1)
    puts "ran #{x} #{y} #{jid.size}"
  end
end
Sidekiq.redis { |c| c.flushdb }
p Plain.get_sidekiq_options, Low.get_sidekiq_options, Under.get_sidekiq_options
p Under.sidekiq_retry_in_block.call(3, nil), Plain.sidekiq_retry_in_block

p Plain.perform_async(1, "two", nil, 2.5, [1, {"a" => true}]).size
p Under.perform_async("x").size
puts queue("default"), queue("low")
p Sidekiq.redis { |c| c.smembers("queues") }.sort

# set, sync
Plain.set(queue: :critical, retry: 5).perform_async(7)
Plain.set("queue" => "critical").set(backtrace: true).perform_async(8)
puts queue("critical")
p Under.set(queue: "x").perform_inline("now")
Under.set(sync: true).perform_async("sync", 2)
t("direct") { Under.new.perform("direct") }

# later
now = Time.now.to_f
Plain.perform_in(3600, 1)
Plain.perform_at(Time.now + 7200, 2)
Plain.set(wait: 10_800).perform_async(3)
Plain.perform_in(-5, "at once")
at = Sidekiq.redis { |c| c.zrange("schedule", 0, -1, "withscores") }
p at.map { |json, s| [shown(json)["args"], ((s - now) / 3600).round, JSON.parse(json).key?("at")] }
p queue("default").size

# bulk
p Plain.perform_bulk([[1], [2], [3]]).map(&:size)
p Under.set(queue: "bulk").perform_bulk((1..5).map { |i| [i] }, batch_size: 2).size
p queue("bulk").map { |j| j["args"] }
p Sidekiq::Client.push_bulk("class" => Plain, "args" => [[1], [2]], "at" => [now + 100, now + 200]).size
p Sidekiq::Client.push("class" => "Elsewhere", "args" => [1], "queue" => "other").size
puts queue("other")
Sidekiq::Client.enqueue(Plain, 1)
Sidekiq::Client.enqueue_to("named", Plain, 1)
Sidekiq::Client.enqueue_to_in("named", 60, Plain, 1)
p queue("named").size, Sidekiq.redis { |c| c.zcard("schedule") }

# what it refuses
t("symbol") { Plain.perform_async(:sym) }
t("object") { Plain.perform_async(Object) }
t("symbol key") { Plain.perform_async({a: 1}) }
t("nested") { Plain.perform_async([1, [Time.at(0).utc]]) }
t("nan") { Plain.perform_async(Float::INFINITY) }
t("no class") { Sidekiq::Client.push("args" => [1]) }
t("args") { Sidekiq::Client.push("class" => Plain, "args" => 1) }
begin
  Sidekiq::Client.push("class" => TinyRedis, "args" => [])
rescue ArgumentError => e
  puts "not a job: #{e.message[/.*TinyRedis/]}" # (its ancestors follow)
end
t("bulk args") { Plain.perform_bulk([1, 2]) }
t("bulk at") { Sidekiq::Client.push_bulk("class" => Plain, "args" => [[1]], "at" => [1, 2]) }
t("retry_for") { Plain.set(retry_for: "x").perform_async }

# middleware: adds to a job, stops one
class Marks
  include Sidekiq::ClientMiddleware
  def initialize(mark) = @mark = mark
  def call(klass, job, queue, pool)
    return false if job["args"] == ["stop"]
    job["mark"] = [@mark, klass.to_s, queue, pool.class.name, redis { |c| c.ping }]
    yield
  end
end
class Second
  def call(_klass, job, _queue, _pool)
    job["second"] = job["mark"].size
    (job["list"] ||= []) << 1
    job["list"] << 2
    job.merge!("more" => job.key?("list"), "gone" => 1)
    job["gone"] = job.delete("gone").to_s + job.fetch("none", "?")
    yield
  end
end
Sidekiq.configure_client do |c|
  c.client_middleware do |chain|
    chain.add Second
    chain.prepend Marks, "m"
  end
end
p Sidekiq.default_configuration.client_middleware.map { |e| e.klass }
p Sidekiq.default_configuration.client_middleware.exists?(Marks)
p Plain.set(queue: "mw").perform_async("go").size, Plain.set(queue: "mw").perform_async("stop")
p Plain.set(queue: "mw").perform_bulk([["go"], ["stop"]]).map { |j| j&.size }
puts queue("mw")
Sidekiq.default_configuration.client_middleware.remove(Marks)
Sidekiq.default_configuration.client_middleware.clear
p Sidekiq.default_configuration.client_middleware.empty?

# what they make of a job is what's checked, sent and run
class Changes
  def initialize(args) = @args = args
  def call(_worker, job, *)
    job["args"] = @args + job["args"]
    p job.select { |k, _| k == "args" }.merge("a" => 1), job.reject { |k, _| k != "queue" }.class, job == "x", job == nil, job == job.to_h
    p job.delete("none") { |k| "no #{k}" }, job.delete("none"), job.key(@args), job.value?(@args), job.compact.size == job.size
    yield
  end
end
class Swallows
  def call(*) = (yield; 5)
end
def changed(*args) = Sidekiq.configure_client { |c| c.client_middleware { |chain| chain.add Changes, args } }
changed(:sym)
t("bulk changed") { Plain.set(queue: "changed").perform_bulk([[1]]) }
t("inline changed") { Under.perform_inline(1) }
t("push changed") { Plain.perform_async(1) }
Sidekiq.default_configuration.client_middleware.clear
changed("first")
p Under.perform_inline(2), Plain.set(queue: "changed").perform_bulk([[1]]).size
p queue("changed").map { |j| j["args"] }
Sidekiq.default_configuration.client_middleware.add Swallows
p Under.perform_sync(3)
Sidekiq.default_configuration.client_middleware.clear
Sidekiq.default_configuration.server_middleware { |chain| chain.add Changes, ["server"] }
p Under.perform_inline(4)
Sidekiq.default_configuration.server_middleware.clear

# another pool, and threads
pool = Sidekiq::RedisConnection.create(url: url(6))
Sidekiq::Client.via(pool) { Plain.perform_async("elsewhere") }
p pool.with { |c| c.llen("queue:default") }, pool.with { |c| c.flushdb }
4.times.map { |i| Thread.new { Plain.set(queue: "threads").perform_async(i) } }.each(&:join)
p queue("threads").map { |j| j["args"][0] }.sort

Sidekiq.default_job_options = {"retry" => 2, "backtrace" => true}
class Fresh; include Sidekiq::Job; end; p Fresh.get_sidekiq_options
Sidekiq.strict_args!(false)
Plain.set(queue: "loose").perform_async(:sym, {a: 1})
puts queue("loose")
Sidekiq.strict_args!
Sidekiq.default_job_options = {"retry" => true, "backtrace" => false}
Sidekiq.redis { |c| c.flushdb }

# Active Job
class Current < ActiveSupport::CurrentAttributes
  attribute :user, :tenant
end
ActiveJob::Base.queue_adapter = :sidekiq
class MailJob < ActiveJob::Base
  queue_as :mail
  sidekiq_options retry: 4, backtrace: 5
  def perform(a, k: 1) = puts("mail #{a} #{k}")
end
class PlainJob < ActiveJob::Base
  def perform(*) = nil
end
p ActiveJob::Base.queue_adapter.class, ActiveJob::Base.queue_adapter_name
job = MailJob.perform_later({a: 1, "b" => :two}, k: Date.new(2026, 1, 2))
p job.provider_job_id.size, job.successfully_enqueued?
puts queue("mail")
MailJob.set(wait: 1.hour).perform_later(1)
PlainJob.set(wait_until: Time.now + 60, queue: "x", priority: 3).perform_later(2)
p Sidekiq.redis { |c| c.zrange("schedule", 0, -1) }.map { |j| shown(j) }
p ActiveJob.perform_all_later(PlainJob.new(1), PlainJob.new(2), MailJob.new(3).set(wait: 5.minutes), MailJob.new(4))
p queue("default").size, queue("mail").size, Sidekiq.redis { |c| c.zcard("schedule") }
begin
  MailJob.perform_later(Object.new)
rescue ActiveJob::SerializationError => e
  puts e.message
end
p ActiveJob::Base.queue_adapter.stopping?

Sidekiq::CurrentAttributes.persist("Current")
Sidekiq.configure_client { |c| c.client_middleware { |ch| ch.add Sidekiq::Middleware::I18n::Client } }
Current.user = "ann"
I18n.with_locale(:fi) { PlainJob.set(queue: "cur").perform_later }
Current.reset
PlainJob.set(queue: "cur").perform_later
puts queue("cur").map { |j| j.slice("cattr", "locale", "wrapped") }
Sidekiq.default_configuration.client_middleware.clear
Sidekiq.redis { |c| c.flushdb }

# only when the transaction commits
Sidekiq.transactional_push!
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:posts) { |t| t.string :title } }
class Post < ActiveRecord::Base
  after_create_commit { |post| TxJob.perform_async(post.id) }
end
class TxJob
  include Sidekiq::Job
  def perform(id) = nil
end
def queued = Sidekiq.redis { |c| c.lrange("queue:default", 0, -1) }.map { |j| JSON.parse(j)["args"][0] }.reverse
Sidekiq.redis { |c| c.flushdb }
Post.transaction do
  p TxJob.perform_async("in").size, queued
end
p queued
Post.transaction do
  TxJob.perform_async("rolled back")
  raise ActiveRecord::Rollback
end
p queued
TxJob.perform_async("outside")
Post.create!(title: "x")
p queued
Sidekiq.redis { |c| c.flushdb }
