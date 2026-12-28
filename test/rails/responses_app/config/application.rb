require "rails"
require "action_controller/railtie"
require "action_cable/engine"

class PlainFormatter < Logger::Formatter
  def call(_severity, _time, _program, message) = "log: #{message}\n"
end

module Responses
  class Application < Rails::Application
    config.load_defaults 8.1
    config.secret_key_base = "0" * 64
    config.eager_load = true
    config.enable_reloading = false
    config.consider_all_requests_local = false
    config.log_tags = [:request_id]
    config.logger = ActiveSupport::Logger.new($stdout)
      .tap { |logger| logger.formatter = PlainFormatter.new }
      .then { |logger| ActiveSupport::TaggedLogging.new(logger) }
    config.log_level = :warn
    config.i18n.available_locales = [:en, :fi]
    config.i18n.fallbacks = true

    # (Lexxy's engine: an initializer it has only with a new enough Rails, and
    # a short name for the settings it changes)
    config.notes = ActiveSupport::OrderedOptions.new
    config.notes.kinds = ActiveSupport::InheritableOptions.new(plain: {})
    if Rails.respond_to?(:application)
      initializer "notes.kind" do |app|
        notes = app.config.notes

        unless notes.kinds.key?(:rich)
          notes.kinds[:rich] = {}
          notes.kind = :rich
        end
      end
    end
  end
end
