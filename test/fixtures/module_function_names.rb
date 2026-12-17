module Red
  def loc(x) = "#{x}!"
  module_function :loc
  public :loc
  def go(x) = loc(x)
end
class Ctl
  include Red
end
p Red.loc(1), Ctl.new.go(2), Ctl.new.loc(3)
