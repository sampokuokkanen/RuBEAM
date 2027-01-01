# A method defined again with another visibility: the last one tells
module Parts
  def x = 1
  private def x = 2
  def y = 1
  private
  public def z = 1
  def w = 1
  def y = 2
  public
  private def b = 1
  def b = 2
  def c = 1
  private :c
  def c = 2
  protected def d = 1
  public def d = 2
  private def e = 1
  public :e
end
class Whole
  def x = 1
  private def x = 2
  private
  public def z = 1
  def w = 1
end
[Parts, Whole].each { |m| p m.public_instance_methods(false).sort, m.private_instance_methods(false).sort }
p Whole.new.z, Whole.new.respond_to?(:x), Whole.new.respond_to?(:w)
