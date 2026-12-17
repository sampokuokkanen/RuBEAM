require "active_support"
require "active_support/concern"
module Nav
  extend ActiveSupport::Concern
  def nav = :nav
end
module Urls
  extend ActiveSupport::Concern
  included do |base|
    helper = Nav
    base.include helper
    base.label = "set"
  end
  module ClassMethods
    attr_accessor :label
  end
end
module Nav
  include Urls
end
class View
  include Urls
end
p View.new.nav, View.label
