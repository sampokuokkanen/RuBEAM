# `Const.class_eval { def … }`, and loops left with break.

module Re
  module Shared
    def human = "default #{sep}"
    private
    def sep = "-"
  end
  class Base; include Shared; end
  class Alt < Base; end
  class Seq < Base
    class Inner; include Shared; end
  end
end
module Re
  Alt.class_eval { def human; "alternation"; end }
  Seq.class_eval         { def human; "seq#{sep}" end }
  Seq::Inner.class_eval { def human = "inner" }
end
Re::Alt.class_eval do
  def two
    human * 2
  end
end
p Re::Base.new.human, Re::Alt.new.human, Re::Seq.new.human, Re::Seq::Inner.new.human, Re::Alt.new.two

def each_until(items, max)
  n = 0
  loop do
    if items.is_a?(Array)
      for i in items
        n += 1
        break if n > max
        yield i
      end
    end
    break
  end
  n
end
r = []
p each_until([1, 2, 3, 4], 2) { |x| r << x }, r
