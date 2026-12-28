# An exception's message is its own, apart from an @message of the program's
class E1 < StandardError
  def initialize(m)
    @message = "mine: #{m}"
    super("other")
  end
  attr_reader :message
end
class E2 < StandardError
  def initialize(m)
    super("other")
    @message = m
  end
  def own = @message
end
class E3 < StandardError
  def initialize(code) = @code = code
end
e = E1.new("a")
e = E2.new("b")
p e.message, e.own, e.instance_variables, e
e = E3.new(4)
p e.message, e.instance_variables
p StandardError.new("x").instance_variables, NameError.new("m", :nn).instance_variables, NameError.new("m", :nn).name
begin; nope; rescue NameError => e; p e.name, e.instance_variables; end
begin; raise ArgumentError; rescue => e; p e.message, e.instance_variables, e.instance_variable_get(:@message); end
begin; raise E3.new(1), "given"; rescue => e; p e.message, e.instance_variables; end
begin; begin; raise "a"; rescue; raise "b"; end; rescue => e; p e.cause.message, e.instance_variables; end
p StandardError.new("x") == StandardError.new("x"), e.exception("zz").message, e.exception.equal?(e)
p E1.new("a").message, E1.new("a").to_s
