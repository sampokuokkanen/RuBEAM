# A superclass in a module that has another name (`O = Outer`)
module Outer
  class A
    def hi = "hi from #{self.class}"
  end
  module Deep
    class C < A
      def deep = true
    end
  end
end
O = Outer
class B < O::A; end
class D < O::Deep::C; end
module App
  Lib = ::Outer::Deep
  Again = Lib
  class E < Lib::C; end
  class F < Again::C
    def hi = super.upcase
  end
  class G < O::A; end
end
[B, D, App::E, App::F, App::G].each { |c| p [c, c.superclass, c.new.hi, c.new.respond_to?(:deep)] }
