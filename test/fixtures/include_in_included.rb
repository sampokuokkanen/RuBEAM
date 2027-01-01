# A module whose `included` hook includes another in the class, with `send` too
module Extra
  def self.included(base) = base.extend(Methods)
  module Methods
    attr_accessor :level
    def note(*names) = (@noted = names)
    def inherited(sub)
      super
      sub.level = (level || 0) + 1
    end
  end
  def extra = "extra of #{self.class}"
end
module Client
  def self.included(base)
    base.extend ClassMethods
    base.send :include, Extra
    base.send(:note, :level)
    base.instance_variable_set(:@level, 1)
  end
  module ClassMethods
    def get = "get #{level}"
  end
  class Basement
    include Client
  end
end
class Mine
  include Client
end
class Sub < Mine; end
p Client::Basement.get, Mine.get, Mine.new.extra, Sub.get, Mine.include?(Extra), Mine.ancestors.take(3)
module Direct
  def self.included(klass)
    super
    klass.include(Extra)
    klass.extend(Extra::Methods)
  end
end
class Other
  include Direct
end
p Other.new.extra, Other.respond_to?(:note), Other.ancestors.take(3)
