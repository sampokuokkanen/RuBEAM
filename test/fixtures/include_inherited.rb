# A module that a superclass has already isn't included again: its methods don't come before the superclass's own
module M
  def foo = "M"
end
class Base
  include M
  def foo = "Base " + super
end
class Sub < Base
  include M
end
p Sub.new.foo, Sub.ancestors.first(4)
class Late
end
class LateSub < Late
  include M
end
class Late
  include M
  def foo = "Late"
end
p LateSub.new.foo, LateSub.ancestors.first(4)
