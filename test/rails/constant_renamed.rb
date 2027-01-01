# A constant that Rails renamed (`deprecate_constant "Old", "New"`) is there by its old name
require "action_controller"
ActionController::RequestForgeryProtection
ActionController.deprecator.silence do
  p ActionController::InvalidAuthenticityToken == ActionController::InvalidCrossOriginRequest
  begin
    raise ActionController::InvalidCrossOriginRequest, "from elsewhere"
  rescue ActionController::InvalidAuthenticityToken => e
    p e.message
  end
end
module Shop
  include ActiveSupport::Deprecation::DeprecatedConstantAccessor
  LIMIT = 3
  deprecate_constant :MAX, "Shop::LIMIT", deprecator: ActiveSupport::Deprecation.new.tap { |d| d.silenced = true }
end
p Shop::MAX
