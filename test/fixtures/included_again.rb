# A module included again below a class that has it: its hook runs, its methods stay behind the class's own
module Listed
  def self.included(k) = (puts "hook #{k}")
  def value = :module
end
module Macros
  def listed! = include(Listed)
end
class Base
  include Listed
  extend Macros
  def value = :base
end
class Child < Base
  listed!
end
p Child.new.value
module Plain
  def value = :module
  def other = :module_other
end
class Top
  include Plain
  def value = :base
end
class Mid < Top
  include Plain
end
class Low < Mid
  include Plain
  def other = [super]
end
p Mid.new.value, Mid.new.other, Low.new.value, Low.new.other
# an instance's reader named as a class method that includes
module Seen
  def listed = :ok
end
module Audits
  def audited = include(Seen)
end
class Watched
  extend Audits
  attr_reader :audited
  audited
end
p Watched.new.listed
# (the superclass gets it after its subclass did)
module Hooked
  def self.included(k) = puts("hooked #{k}")
  def who = "Hooked"
end
class After; end
class AfterSub < After
  include Hooked
end
class After
  include Hooked
  def who = "After"
end
class AfterLow < AfterSub
  include Hooked
  def who = "low " + super
end
p AfterSub.new.who, AfterLow.new.who, AfterSub.ancestors.first(3)
