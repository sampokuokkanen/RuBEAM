# attr_reader with a list of names worked out as the program runs, which may be empty
class Box
  attr_accessor :a
  def initialize = @a = 1
end
def declare(klass, *names)
  p klass.attr_reader(*names.reject { |n| klass.method_defined?(n) })
  p klass.attr_writer(*names.reject { |n| klass.method_defined?("#{n}=") })
end
declare(Box, :a)
declare(Box)
declare(Box, :a, :b)
box = Box.new
box.b = 3
p box.a, box.b
