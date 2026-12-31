module Loud
  def name2 = super.upcase
end
class A
  def self.name2 = "a"
  singleton_class.prepend Loud
end
class B
  class << self
    def name2 = "b"
    prepend Loud
  end
end
class C
  def self.name2 = "c"
end
C.singleton_class.prepend(Loud)
p A.name2, B.name2, C.name2

module Deep
  module Er
    class E; def self.name2 = "e"; end
  end
  Er::E.singleton_class.prepend(Loud)
  class F
    class << self
      def name2 = "f"
    end
  end
  F.singleton_class.include(Comparable)
end
p Deep::Er::E.name2, Deep::F.name2
