class ApplicationNotifier < Noticed::Event
  class Printed < Noticed::DeliveryMethod
    required_options :as

    def deliver = puts("#{config[:as]} to #{recipient.name}: #{notification.message} (#{evaluate_option(:mark)})")
  end

  notification_methods do
    def message = "something"
    def shout = message.upcase
  end
end
