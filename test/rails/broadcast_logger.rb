# What's set on a broadcast logger is set on each of its loggers; one made a tagged logger
require "active_support"
require "active_support/broadcast_logger"
require "active_support/logger"
require "active_support/tagged_logging"

class Plain
  def initialize(name) = @name = name
  def call(severity, _time, _progname, message) = "#{@name} #{severity} #{message}\n"
end

logger = ActiveSupport::BroadcastLogger.new(ActiveSupport::Logger.new(STDOUT), ActiveSupport::Logger.new(STDOUT))
logger.formatter = Plain.new("f")
logger.level = Logger::WARN
p logger.level, logger.broadcasts.map(&:level), logger.formatter.class
logger.info "not logged"
logger.warn "logged twice"
logger.info!
logger.info "now logged twice"
logger.error!
p logger.info?, logger.error?, logger.level

logger.debug!
one = ActiveSupport::BroadcastLogger.new(ActiveSupport::Logger.new(STDOUT))
tagged = ActiveSupport::TaggedLogging.new(one).tagged("boot")
tagged.info "started"
again = ActiveSupport::TaggedLogging.new(one)
again.tagged("a", "b") { again.info "in both" }
again.info "no tags"
one.info "plain"
p tagged.class, tagged.broadcasts.size, tagged.respond_to?(:tagged), tagged.formatter.current_tags
