# Which subscribers hear an event is kept between events (Corundum:
# Fanout#groups_for, Native::Notify) until a setting it depends on changes, or
# while this process has one of its own: each such change shows at once.
require "active_record"
require "logger"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:posts) { |t| t.string :title } }
class Post < ActiveRecord::Base; end
Post.create!(title: "a")

class Lines
  @text = ""
  def self.add(s) = @text += s
  def self.take = @text.tap { @text = "" }
end
class Device
  def write(s) = Lines.add(s)
  def close = nil
end
class Counter
  @n = 0
  def self.add = @n += 1
  def self.take = @n.tap { @n = 0 }
end

def query(label)
  Post.find(1)
  logged = Lines.take.lines.map { |l| l.gsub(/\e\[[\d;]*m/, "").gsub(/\([\d.]+ms\)/, "(T)").strip }
  puts "#{label}: #{logged.inspect} #{Counter.take}"
end

logger = ActiveSupport::Logger.new(Device.new)
logger.formatter = ->(_, _, _, msg) { "#{msg}\n" }
logger.level = Logger::INFO
ActiveRecord::Base.logger = logger
query "info"
query "info again"

ActiveRecord::Base.logger.level = Logger::DEBUG
query "debug"
ActiveRecord::Base.logger.silence { query "silenced" }
query "after silence"
ActiveRecord::Base.logger.with_level(:info) { query "with_level info" }
query "after with_level"

sub = ActiveSupport::Notifications.subscribe("sql.active_record") { |*| Counter.add }
query "subscribed"
ActiveSupport::Notifications.unsubscribe(sub)
query "unsubscribed"

ActiveRecord::Base.logger.level = Logger::WARN
query "warn"

class Reported
  @list = []
  def self.add(x) = @list += [x]
  def self.take = @list.tap { @list = [] }
  def emit(event) = Reported.add(event[:name])
end
ActiveSupport.event_reporter.subscribe(Reported.new) { |e| e[:name].start_with?("active_record.") }
query "reporter"
p Reported.take
ActiveSupport.event_reporter.with_debug { query "with_debug" }
p Reported.take
query "after with_debug"
p Reported.take

queries = ActiveRecord::Base.collecting_queries_for_explain { Post.find(1) }
p queries.map(&:first)
query "after explain"

# a subscriber of its own, silenced as it decides at each event
class Quiet
  @on = true
  def self.on = @on
  def self.on=(v)
    @on = v
  end
  def silenced?(_name) = Quiet.on
  def start(*) = nil
  def finish(*) = Counter.add
end
ActiveSupport::Notifications.subscribe("sql.active_record", Quiet.new)
query "quiet subscriber silenced"
Quiet.on = false
query "quiet subscriber heard"
