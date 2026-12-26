require "active_support"
require "active_support/concern"
require "active_support/core_ext/module/redefine_method"
# A class's own singleton method, also one from a concern's `included` block, wins
# over a module's it's extended with later; super reaches that one
module Helps
  extend ActiveSupport::Concern
  included do
    redefine_singleton_method(:helps) { @helps || :none }
    self.helps = :own
  end
  module ClassMethods
    attr_writer :helps
  end
end
module Views
  extend ActiveSupport::Concern
  module ClassMethods
    def helps; end
  end
end
module Layouts
  extend ActiveSupport::Concern
  include Views
end
class One
  include Helps
  include Views
  p helps
end
class Two
  include Helps
  include Layouts
  p helps
end
class Three
  include Views
  include Helps
  p helps
end
class Five
  def self.helps = :body
  include Views
  p helps
end
class Six < Two
  p helps
end

module Named
  extend ActiveSupport::Concern
  module ClassMethods
    def label(x = 1) = "module's #{x}"
    def kind = "kind of #{name}"
  end
end
class Seven
  def self.label(x = 1) = "own, then #{super}"
  include Named
  p label, label(2), kind
end
class Eight
  include Named
  def self.label(x = 1) = "own after, then #{super}"
  p label(3)
end
class Nine < Seven
  def self.label(x = 1) = "Nine, #{super(4)}"
  p label
end
