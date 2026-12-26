# RuBEAM: `add_delivery_method :smtp, …` declares smtp_settings, an attribute
# whose name is made at run time, where a compiled class can't get one. Rails'
# own are declared here first, and it leaves those that exist. (Another delivery
# method needs its own: `class_attribute :x_settings` in ActionMailer::Base.)
require "abstract_controller"

module ActionMailer
  class Base < AbstractController::Base
    class_attribute :smtp_settings
    class_attribute :file_settings
    class_attribute :sendmail_settings
    class_attribute :test_settings
  end
end
