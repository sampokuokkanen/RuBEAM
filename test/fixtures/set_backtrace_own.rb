# A class with a set_backtrace of its own (optparse's errors have one): the others keep Exception's
class Trimmed < StandardError
  def set_backtrace(lines) = super(lines.to_a.first(1))
end
class Missing < NoMethodError; end

UNSET = Missing.new("unset").tap do |error|
  error.set_backtrace([].freeze)
end.freeze
p UNSET.backtrace, UNSET.message

def with_lines(e) = (e.set_backtrace(["z", "y"]); e.backtrace)
p with_lines(Missing.new("a")), with_lines(Trimmed.new("b")), with_lines(RuntimeError.new("c"))
begin
  raise UNSET
rescue NoMethodError => e
  p e.message, e.backtrace.class
end

class Proxy
  def instance_variable_set(name, value) = super(name, "proxied #{value}")
  def instance_exec(*) = "never"
end
class Plain
  def set = (instance_variable_set(:@x, 1); @x)
end
x = Plain.new
x.instance_variable_set(:@y, 2)
p x.instance_variable_get(:@y), x.set, x.instance_exec(3) { |n| n + @y }
y = Proxy.new
y.instance_variable_set(:@y, 2)
p y.instance_variable_get(:@y), y.instance_exec { 1 }
