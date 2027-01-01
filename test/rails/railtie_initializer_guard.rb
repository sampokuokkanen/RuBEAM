# An initializer that mixes a module into a class, after a `next` that leaves it: the class
# is as it was
require "rails"
require "action_controller/railtie"
module Sweet; def save = "sweet " + super; def sweet = 1; end
class Target; def save = "plain"; end
class Other; end
class GemTie < Rails::Railtie
  config.sweetener = ActiveSupport::OrderedOptions.new
  initializer "sweet" do |app|
    next unless app.config.sweetener.enabled
    Target.prepend(Sweet)
    Other.include(Sweet)
  end
end
class Third; end
class LoopTie < Rails::Railtie
  initializer "looped" do
    while true
      break
    end
    [1, 2].each { |i| next if i == 1 }
    Third.include(Sweet)
  end
end
class App < Rails::Application
  config.load_defaults 8.1
  config.eager_load = false; config.enable_reloading = false
  config.logger = Logger.new(nil)
  config.secret_key_base = "x" * 64
end
App.initialize!
p Target.new.save, Other.include?(Sweet), Other.new.respond_to?(:sweet)
p Third.new.sweet
