require "rails"
require "action_controller/railtie"
require "action_mailer/railtie"

# A gem's delivery method, as Resend's and Letter Opener's railties add theirs
class PostBox
  attr_reader :settings
  def initialize(settings) = @settings = settings
  def deliver!(mail) = puts("PostBox #{settings.inspect}: #{mail.subject}")
end

class PostBoxRailtie < Rails::Railtie
  ActiveSupport.on_load(:action_mailer) { add_delivery_method :post_box, PostBox }
  initializer "other.delivery" do
    ActiveSupport.on_load :action_mailer do
      ActionMailer::Base.add_delivery_method(:other_box, PostBox, street: "Main")
    end
  end
end

class MailApp < Rails::Application
  config.eager_load = false
  config.enable_reloading = false
  config.logger = Logger.new(IO::NULL)
  config.secret_key_base = "x" * 64
  config.hosts.clear
  config.action_mailer.delivery_method = :test
  config.action_mailer.default_url_options = { host: "example.test", protocol: "https" }
  config.action_mailer.default_options = { from: "app@example.test" }
end
