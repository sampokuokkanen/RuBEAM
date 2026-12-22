# visibility in class_eval'd text: the methods are defined, and private ones
# aren't listed or answered for
class A; end
A.class_eval("private def x = 1")
a = A.new
p a.send(:x), a.respond_to?(:x), a.respond_to?(:x, true)
p A.instance_methods(false), A.private_instance_methods(false)

class B; end
B.class_eval <<~RUBY
  def before = 1
  private
  def hidden = 2
  public
  def shown = hidden + 1
  def named = 4
  private :named
  protected def guarded = 5
  def self.made = :made
RUBY
b = B.new
p b.before, b.shown, B.made, b.send(:named), b.send(:guarded)
p B.instance_methods(false).include?(:hidden), B.instance_methods(false).include?(:shown)
p b.respond_to?(:hidden), b.respond_to?(:named), b.respond_to?(:shown)

# defined again, public
A.class_eval("def x = 10")
p a.x, a.respond_to?(:x), A.instance_methods(false)

# in a subclass, over a private one
class C < A; end
A.class_eval("private def y = 1")
C.class_eval("def y = 2")
p C.new.respond_to?(:y), A.new.respond_to?(:y), C.new.y
