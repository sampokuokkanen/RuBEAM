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
