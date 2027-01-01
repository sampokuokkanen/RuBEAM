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

# `inherited` written a second time in the same ClassMethods: its super is the class's above
module Counting
  extend ActiveSupport::Concern
  class_methods do
    def inherited(k) = (super; puts("first #{k}"))
    def kind = "first"
    alias_method :old_kind, :kind
  end
end
module Counting
  class_methods do
    def inherited(k) = (super; puts("second #{k}"))
    def kind = "second after #{old_kind}"
  end
end
class Counter
  def self.inherited(k) = (super; puts("Counter's #{k}"))
end
class Tally < Counter
  include Counting
end
class Sum < Tally; end
p Sum.kind

# a class's own class method over the concern's, and written a second time: its super stays the concern's
module Greets
  extend ActiveSupport::Concern
  module ClassMethods
    def hi = "Greets"
    def inherited(k) = (super; puts("Greets #{k}"))
  end
end
class Twice
  include Greets
  def self.hi = "first, " + super
  def self.inherited(k) = (super; puts("once #{k}"))
end
class Twice
  def self.hi = "second, " + super
  def self.inherited(k) = (super; puts("twice #{k}"))
end
class First
  include Greets
  def self.hi = "alone"
  def self.hi = "then, " + super
end
class After < First
  include Greets
  def self.hi = "after " + super
end
class Thrice < Twice; end
p Twice.hi, First.hi, After.hi, Thrice.hi

# modules included after the class's own method
module Waves
  extend ActiveSupport::Concern
  class_methods do
    def hi = "Waves, " + super
  end
end
module Bows
  extend ActiveSupport::Concern
  class_methods do
    def hi = "Bows, " + super
  end
end
class Polite
  def self.hi = "Polite, " + super
  include Greets
  include Waves
  include Bows
end
class Curt
  def self.hi = "Curt"
  include Greets
  include Waves
end
class Curt
  include Bows
  def self.hi = "Less curt, " + super
end
p Polite.hi, Curt.hi

# a method that `alias` keeps before it's written again
module Labels
  extend ActiveSupport::Concern
  class_methods do
    def label = "old"
    alias old_label label
    def label = old_label + " new"
  end
end
class Labelled
  include Labels
end
p Labelled.label
