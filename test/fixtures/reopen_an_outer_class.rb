# X.class_eval { def … } and X.include(M) in a body where X is a class from outside it
class User; def name = "n"; end
module Helpers; def upper = name.upcase; end
module Deep
  LIMIT = 7
  module Patch
    module Extra; def extra = "#{name} #{LIMIT}"; end
    User.class_eval do
      def shout = "#{name.upcase}!#{LIMIT}"
    end
    User.include(Extra)
    User.include(Helpers)
    def self.make = User.new
    class Own; def one = 1; end
    Own.class_eval do
      def two = one + 1
    end
    class Holder
      User.class_eval do
        def held = "held"
      end
    end
  end
end
u = Deep::Patch.make
p u.class, u.name, u.shout, u.extra, u.upper, u.held, Deep::Patch::Own.new.two, User.include?(Deep::Patch::Extra)
p Deep::Patch.constants.sort, Deep::Patch::Holder.constants
# a class that Struct.new or Class.new made, and one of the superclass's
Spot = Struct.new(:x, :y) do
  def to_s = "plain"
end
Blank = Class.new
class Holding
  class Item; def i = "plain"; end
end
module Deeper
  module Mixed; def mix = :mix; end
  Spot.class_eval do
    def to_s = "patched"
  end
  Blank.include(Mixed)
end
class Owning < Holding
  Item.class_eval do
    def i = "patched"
  end
end
puts Spot.new(1, 2).to_s, Holding::Item.new.i, Blank.new.mix
# the superclass's before the one at the top
class Thing; def i = "top"; end
class Keeps; class Thing; def i = "plain"; end; end
class Owns < Keeps
  Thing.class_eval do
    def i = "patched"
  end
end
puts Thing.new.i, Keeps::Thing.new.i
