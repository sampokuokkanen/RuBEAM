# Notifications' subscriber kinds on the block form of instrument: event
# objects, timed and monotonic blocks, evented objects; the payload as the
# block left it; exceptions from the block and from subscribers.
require "active_support"
require "active_support/notifications"

N = ActiveSupport::Notifications

class Evented
  attr_reader :log
  def initialize = (@log = [])
  def start(name, id, payload) = (puts "evented start #{name} #{payload[:n]}")
  def finish(name, id, payload) = (puts "evented finish #{name} #{payload.slice(:n, :status).inspect}")
end

N.subscribe("a.test") { |event| puts "object #{event.name} #{event.payload.inspect} #{event.duration >= 0}" }
N.subscribe("a.test") { |name, start, finish, id, payload| puts "timed #{name} #{payload[:status]} #{finish >= start} #{start.class}" }
N.monotonic_subscribe("a.test") { |name, start, finish, id, payload| puts "monotonic #{name} #{(finish - start) >= 0} #{start.class}" }
N.subscribe("a.test", Evented.new)

r = N.instrument("a.test", n: 1) { |payload| payload[:status] = 200; :result }
p r

begin
  N.instrument("a.test", n: 2) { raise ArgumentError, "boom" }
rescue => e
  p [e.class, e.message]
end

N.subscribe("b.test") { |event| p [event.name, event.payload[:exception]] }
begin
  N.instrument("b.test", n: 3) { raise "inner" }
rescue => e
  p e.message
end

N.subscribe("c.test") { |event| raise "subscriber failed" }
begin
  N.instrument("c.test") { puts "c ran" }
rescue => e
  p [e.class, e.message]
end

N.subscribe("d.test") { |event| raise "first" }
N.subscribe("d.test") { |event| raise "second" }
begin
  N.instrument("d.test") { puts "d ran" }
rescue => e
  p [e.class, e.message]
end

p N.instrument("nobody.test", n: 4) { |payload| payload[:n] + 1 }
p N.instrument("a.test")
