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
