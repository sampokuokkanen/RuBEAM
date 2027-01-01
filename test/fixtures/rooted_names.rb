# `module ::X` in a module, another name of a rooted constant, and a Ractor of one's own
module Alias; def who = :top; end
module Wrong; def who = :wrong; end
module Target; def who = :root; end
module Outer
  module ::Foreign; Alias = Wrong; end
  module Foreign
    class K; include Alias; end
  end
  module Target; def who = :nested; end
  Al = ::Target
  Near = Target
  class L; include Al; end
  class M; include Near; end
  class Ractor; def self.current = "custom"; end
  p Ractor.current
end
p Outer::Foreign::K.new.who, Outer::L.new.who, Outer::M.new.who
p Ractor.current == Ractor.main, Ractor.main != Ractor.current

# made shareable, without asking whether there's a Ractor: frozen
module Limits
  TABLE = Ractor.make_shareable({ low: [1, 2], high: "x" })
  def self.names = @names ||= Ractor.make_shareable(TABLE.keys.map(&:to_s))
end
p Limits::TABLE, Limits::TABLE.frozen?, Limits.names, Limits.names.frozen?

# a program's own Ractor, in a module opened twice
module Far
  class Inner
    def self.go(x) = Ractor.make_shareable(x)
    def self.main? = Ractor.current == Ractor.main
  end
end
module Far
  module Ractor
    def self.make_shareable(x) = [:far, x]
    def self.current = 1
    def self.main = 2
  end
end
p Far::Inner.go(1), Far::Inner.main?, Ractor.make_shareable("a")
