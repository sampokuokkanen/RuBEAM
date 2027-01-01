# A concern opened again to include another: the classes that include it afterwards
# get both, those before only what it had (Jbuilder does it to ActionController::ApiRendering).
require "active_support"
require "active_support/concern"

module Named
  extend ActiveSupport::Concern
  included { puts "Named in #{self}" }
  def named = "named"
end

module Counted
  extend ActiveSupport::Concern
  included do
    puts "Counted in #{self}"
    @count = 3
  end
  def counted = "counted by #{self.class.count}"
  class_methods do
    def count = @count
  end
end

module Listed
  extend ActiveSupport::Concern
  module ClassMethods
    def list = "list of #{self}"
  end
end

class Before
  include Named
end

module Named
  include Counted, Listed
end

module Outer
  class After
    include Named
  end
end

class Child < Outer::After; end

p Before.new.named, Before.respond_to?(:list), Before.respond_to?(:count), Before.new.respond_to?(:counted)
p Outer::After.list, Outer::After.count, Outer::After.new.named, Outer::After.new.counted
p Child.list, Child.count, Child.new.named
p Before.ancestors.take(2), Outer::After.ancestors.take(4)

module Spoken
  def named = "#{super}, spoken"
end
module Quiet
  extend ActiveSupport::Concern
  def named = "#{super}, quietly"
end
module Voice
  extend ActiveSupport::Concern
  def named = "#{super}, aloud"
end
module Voice
  include Spoken, Quiet
end
class Plain
  def named = "plain"
end
class Speaker < Plain
  include Voice
end
p Speaker.new.named, Speaker.ancestors.take(4)
