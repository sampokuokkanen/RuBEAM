# A controller's options read its superclass's as they are now: a setting
# made on ActionController::Base after a subclass exists reaches the subclass,
# and the subclass's own settings stay its own.
require "action_controller"

class EarlyController < ActionController::Base; end
class LaterController < EarlyController; end

p EarlyController.config[:logger].nil?
ActionController::Base.config.my_setting = 5
ActionController::Base.logger = :base_logger
p ActionController::Base.config.my_setting, EarlyController.config[:my_setting], LaterController.config.my_setting
p EarlyController.logger, LaterController.logger

EarlyController.config.my_setting = 6
p ActionController::Base.config.my_setting, EarlyController.config.my_setting, LaterController.config.my_setting
p EarlyController.config.key?(:my_setting), LaterController.config.key?(:my_setting), LaterController.config.key?(:nope)
p LaterController.config.overridden?(:my_setting), EarlyController.config.overridden?(:my_setting)
p LaterController.config.to_h.slice(:my_setting, :logger)
p LaterController.config.keys.include?(:my_setting)

ActionController::Base.logger = :changed
p LaterController.logger, LaterController.new.logger
p EarlyController.new.config[:my_setting]

# the defaults Rails' own modules set when they're included, and a class
# that's opened again keeps what it had
class LaterController
  config.reopened = true
end
class EarlyController < ActionController::Base; end
p ActionController::Base.perform_caching, ActionController::Base.default_static_extension, EarlyController.config.my_setting
p ActionController::Base.allow_forgery_protection, LaterController.config.reopened
