# `super` in a class's own `self.inherited`: the superclass's, and the modules' it extends
module Named
  def inherited(k)
    super
    puts "Named #{k}"
  end
end

module Counted
  def inherited(k)
    puts "Counted #{k}"
    super
  end
end

class Base
  extend Named
  extend Counted

  def self.inherited(k)
    super
    puts "Base #{k} < #{k.superclass}"
  end
end

class Middle < Base
  def self.inherited(k)
    puts "before #{k}"
    super(k)
    puts "Middle #{k}"
  end
end

class Leaf < Middle; end

class Quiet < Base
  def self.inherited(k) = nil
end
class Hush < Quiet; end

# nothing above but Class's
class Alone
  def self.inherited(k) = (super; puts("Alone #{k}"))
end
class Pair < Alone; end

class Listed
  @list = []
  class << self
    attr_reader :list

    def inherited(k)
      super
      Listed.list << k.name
    end
  end
end
class One < Listed; end
class Two < One; end
p Listed.list
