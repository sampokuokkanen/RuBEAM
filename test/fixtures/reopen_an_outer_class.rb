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
