# `super` through a module that includes another one with the same method,
# included after yet others that have it too
module Core
  def setup = @log = ["core"]
end
module Store
  def setup
    super
    @log += ["store"]
  end
end
module ModelDirty
  def setup
    super
    @log += ["model dirty"]
  end
end
module Dirty
  include ModelDirty
  def setup
    super
    @log += ["dirty"]
  end
end
module Stamp
  def setup
    super
    @log += ["stamp"]
  end
end
module All
  include Core
  include Dirty
  include Stamp
end
module Again
  include Stamp
end

class Base
  include Core
  include Store
  include Dirty
  include Stamp
  include Again
  attr_reader :log
end
class Own
  include Core
  include Dirty
  attr_reader :log
  def setup
    super
    @log += ["own"]
  end
end
class Whole
  include All
  attr_reader :log
end
class Parent
  attr_reader :log
  def setup = @log = ["parent"]
end
class Child < Parent
  include Dirty
  include Stamp
end

[Base, Own, Whole, Child].each do |c|
  x = c.new
  x.setup
  p x.log
end

# a module two others include comes once, where it was first
module Root
  def who = ["root"]
end
module Left
  include Root
  def who = ["left"] + super
end
module Right
  include Root
  def who = ["right"] + super
end
module Both
  include Left
  include Right
end
class Diamond
  include Left
  include Right
end
class ThroughOne
  include Both
end
class OwnDiamond
  include Left
  include Right
  def who = ["own"] + super
end
p Diamond.new.who, ThroughOne.new.who, OwnDiamond.new.who
