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
# a change of it is one of what it's called now
require "active_support/all"
ActiveSupport.deprecator.silence do
  Time::DATE_FORMATS[:month_of] = "%B %Y"
  ::Date::DATE_FORMATS.merge!(brief: "%d.%m.")
end
p Time.utc(2020, 1, 2).to_fs(:month_of), Date.new(2020, 1, 2).to_fs(:brief), Time.utc(2020, 1, 2).to_fs(:db)
# Ruby's own, with names
class Old
  LAST = 1
  FIRST = 2
  deprecate_constant "LAST", "FIRST"
end
p Old::LAST, Old::FIRST
# another Shop, in a module of its own: its MAX is no old name
module Outer
  module Shop
    MAX = 9
  end
  def self.max = [Shop::MAX, ::Shop::MAX]
end
class Outer::Inner
  def max = Shop::MAX
end
p Outer.max, Outer::Shop::MAX, Outer::Inner.new.max
