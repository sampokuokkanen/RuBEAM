# at_exit: the last block given runs first, whatever the one before it did
class Service
  def initialize(name) = @name = name

  def start
    at_exit { stop }
    self
  end

  def stop = puts("#{@name} stopped")
end

at_exit { puts "first given, last run" }
at_exit do
  puts "gives another"
  at_exit { puts "which runs next" }
end
p Service.new("mail").start.class
p at_exit { exit 0 }.class
at_exit { raise "lost" }
def helper = at_exit { puts "from a method" }
helper
puts "the program's end"
