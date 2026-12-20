# Notifications around queries: Rails' own subscribers attached at load, the
# payload a subscriber sees (filled in after the query started), prepared
# statements kept, and changed-row counts from the native query.
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :posts do |t|
    t.string :title
  end
end

class Post < ActiveRecord::Base
end

n = ActiveSupport::Notifications.notifier
p n.listening?("sql.active_record")
p n.listeners_for("sql.active_record").map { |l| l.class.name }
p ActiveSupport.event_reporter.subscribers.map { |s| s[:subscriber].class.name }
p ActiveRecord::StructuredEventSubscriber.send(:subscriber).patterns.keys.sort

class Recorder
  attr_reader :seen
  def initialize = @seen = []
  # (schema lookups left out: Corundum makes one more than CRuby, see the README)
  def call(event)
    pl = event.payload
    return if pl[:name] == "SCHEMA"
    STDOUT.puts [event.name, pl[:name], pl[:row_count], pl[:affected_rows], pl[:sql].split.first, event.duration >= 0].inspect
  end
end
sub = ActiveSupport::Notifications.subscribe("sql.active_record", Recorder.new)
ActiveSupport::Notifications.subscribe("sql.active_record") do |name, start, finish, id, payload|
  next if payload[:name] == "SCHEMA"
  STDOUT.puts ["timed", name, payload[:row_count], finish >= start].inspect
end

3.times { |i| Post.create!(title: "t#{i}") }
Post.find(2)
Post.order(:id).to_a
Post.where(title: ["t0", "t1"]).update_all(title: "x")
Post.where(title: "x").delete_all
Post.with_connection { |c| c.select_all("SELECT 1 AS one WHERE 1 = ?", "Raw", [1], preparable: true) }

Post.with_connection do |c|
  before = c.instance_variable_get(:@statements).length
  Post.find(3)
  Post.find(3)
  p c.instance_variable_get(:@statements).length - before
end
ActiveSupport::Notifications.unsubscribe(sub)
