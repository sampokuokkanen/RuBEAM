# Class methods of the program called using and load_lexer, next to a refinement's using
class A
  def self.using(x) = (@db = x)
  def self.db = @db
  def self.load_lexer(x) = puts("lexer #{x}")
end
class B; end
module Shout
  refine String do
    def shout_it = upcase + "!"
  end
end
using Shout
class C < A
  using B
  load_lexer "html.rb"
end
p C.db, "a".shout_it
module Empty; end
using Empty
p A.using(1)
# in a class that has none, next to those that have: of its own, from above, mixed in by a hook
class D
  using Empty
end
class E < C
  class << self
    def given = @given
  end
  using Empty
end
p E.db
module Tools
  def self.included(base) = base.extend(Words)
  module Words
    def using(x) = (@used = [x])
    def used = @used
  end
end
class F
  include Tools
  using Empty
end
class G
  class << self
    def using(x) = puts("G uses #{x}")
  end
  using Empty
end
p F.used
# an object's own, called in its methods
class Own
  def using(mod) = :own
  def go = using(Empty)
  def go2 = [1].map { using Empty }
end
p Own.new.go, Own.new.go2
class H
  using Empty
end
