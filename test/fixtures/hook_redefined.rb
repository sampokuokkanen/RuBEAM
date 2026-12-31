# A module's hook defined again, as a patch does
module Late
  class << self
    def included(base) = puts("the first, #{base}")
    def extended(base) = puts("extended")
  end
end

module Changed
  def self.included(base)
    base.class_eval { def from = "the first" }
  end
end

module Late
  class << self
    def included(base)
    end
  end
end

module Changed
  def self.included(base)
    base.class_eval { def from = "the second" }
  end
end

class One
  include Late
  include Changed
end

class Two
  extend Late
end
Late.included(One)
p One.new.from, One.include?(Late), Two.is_a?(Late)
