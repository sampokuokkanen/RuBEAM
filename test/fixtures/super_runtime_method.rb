# `super` from a compiled method into one defined at run time, in a module
# included at run time (as Rails' generated attribute readers are)
class Base0
  def self.gen!(name)
    m = Module.new
    include m
    # (a computed string: compiled as the program runs)
    m.module_eval(["def #{name}", " = @t + 1"].join)
  end
end

class Rec < Base0
  def initialize(t)
    @t = t
  end

  def title = super * 2
  def plain = "plain #{super}"

  # (arguments passed on)
  def sum(a, b = 1) = super(a, b) + 1
end

Rec.gen!("title")
Rec.gen!("plain")
Base0.class_eval(["def s", "um(a, b) = a + b + @t"].join)
r = Rec.new(20)
p r.title, r.plain, r.sum(1), r.sum(1, 2)
p Rec.instance_method(:title).owner
