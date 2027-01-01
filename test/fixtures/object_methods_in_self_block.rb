# Methods every object has, called in a block that runs with another self
class Runner
  def initialize(v) = @v = v
  def run(&b) = instance_exec(&b)
  def secret = "s"
  def inspect = "runner"
  def ==(o) = o == :runner
end
class U
  def initialize = @v = "mine"
  def go(r) = r.run { instance_variable_get(:@v) }
  def asks(r) = r.run { [respond_to?(:secret), is_a?(Runner), inspect, self.class, method(:secret).call, instance_variables] }

  def same(r) = r.run { self == :runner }
  def plain(r) = r.run { puts "here"; format("%d", 3) }
end
r = Runner.new("runner's")
p U.new.go(r), U.new.asks(r), U.new.same(r), U.new.plain(r)
