# rubeam: prepended from the start, where the gem prepends it when tracing is set up. It does nothing for an event
# that tracing hasn't subscribed to, so there's nothing to remove either.
module Sentry::Rails::Tracing
  module SentryNotificationExtension
    def instrument(name, payload = {}, &block)
      if Sentry::Rails::Tracing.subscribed_tracing_events.include?(name)
        payload[START_TIMESTAMP_NAME] = Time.now.utc.to_f if name[0] != "!" && payload.is_a?(Hash)
      end

      super(name, payload, &block)
    end

    # (a query's `instrument` without a block: patches/active_support/notifications.after.rb)
    def __rubeam_open(name, payload)
      payload[START_TIMESTAMP_NAME] = Time.now.utc.to_f if Sentry::Rails::Tracing.subscribed_tracing_events.include?(name)
      super
    end
  end

  @subscribed_tracing_events = []

  def self.subscribed_tracing_events = @subscribed_tracing_events
  def self.patch_active_support_notifications = nil
  def self.remove_active_support_notifications_patch = nil
end

class ActiveSupport::Notifications::Instrumenter
  prepend Sentry::Rails::Tracing::SentryNotificationExtension
end
