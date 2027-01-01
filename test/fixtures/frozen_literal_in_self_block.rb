# a changing call on a frozen literal, in a block that runs with another self
class Env
  def check
    yield
  rescue FrozenError => e
    puts e.message
  end
  def run(&b) = instance_exec(&b)
end
Env.new.run do
  check { "  hello  ".freeze.strip!("-") }
  check { "a".freeze << "b" }
  [1].each do
    check { "  hello  ".freeze.strip! }
    check { [3, 1].freeze.sort! }
    l = -> { "-x".freeze.strip!("-") }
    check { l.call }
  end
end
