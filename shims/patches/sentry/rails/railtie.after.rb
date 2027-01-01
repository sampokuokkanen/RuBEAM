# rubeam: what the railtie includes and prepends once the application has started, if Sentry was set up, is in the
# classes from the start: none of it does anything without Sentry (`Sentry.initialized?`).
require "sentry/rails/controller_methods"
require "sentry/rails/controller_transaction"
require "sentry/rails/overrides/streaming_reporter"
require "sentry/rails/breadcrumb/active_support_logger"

if defined?(ActionController)
  require "action_controller"
  require "action_controller/base"
  require "action_controller/api"
  require "action_controller/metal/live"

  class ActionController::Base
    include Sentry::Rails::ControllerMethods
    include Sentry::Rails::ControllerTransaction
  end

  class ActionController::API
    include Sentry::Rails::ControllerMethods
    include Sentry::Rails::ControllerTransaction
  end

  module ActionController::Live
    prepend Sentry::Rails::Overrides::StreamingReporter
  end
end

if defined?(ActionView)
  require "action_view"
  require "action_view/renderer/streaming_template_renderer"

  class ActionView::StreamingTemplateRenderer::Body
    prepend Sentry::Rails::Overrides::StreamingReporter
  end
end

class Sentry::Railtie
  def extend_controller_methods = nil
  def override_streaming_reporter = nil
end
