# Objects memoized on a class by a thread that has ended: the cable server of an app that
# doesn't mount it, and a library's deprecator.
require "logger"
require "active_support"
require "action_cable"
require "action_cable/subscription_adapter/async"

ActionCable::Server::Base.config.logger = Logger.new(nil)
ActionCable::Server::Base.config.cable = { "adapter" => "async" }
3.times { p Thread.new { ActionCable.server.broadcast("room", { a: 1 }); :sent }.value }
ActionCable.server.broadcast("room", { a: 1 })
p ActionCable.server.config.cable, Thread.new { ActionCable.server.config.cable }.value

module Library
  def self.deprecator = @deprecator ||= ActiveSupport::Deprecation.new("2.0", "Library")
  def self.old = deprecator.warn("old is deprecated")
end
Warned = Queue.new
Thread.new { Library.deprecator.behavior = ->(message, _, _, gem) { Warned << [message[/\A.*?deprecated/], gem] } }.join
2.times { Thread.new { Library.old }.join }
p Warned.size, Warned.pop
p Thread.new { Library.deprecator.silence { Library.old; :quiet } }.value, Warned.size
# set in one thread, and so for all
Library.deprecator.silenced = true
Thread.new { Library.old }.join
p Warned.size, Thread.new { Library.deprecator.silenced }.value
Library.deprecator.silenced = false
begin
  Thread.new { Library.deprecator.disallowed_warnings = [:gone] }.join
  Library.deprecator.disallowed_behavior = :raise
  Thread.new { begin; Library.deprecator.warn("gone"); rescue ActiveSupport::DeprecationException => e; p e.class; end }.join
end
