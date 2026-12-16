# method_missing that changes self: the change reaches the caller's variable
class Bag
  def initialize = @h = {}
  def method_missing(name, *args)
    n = name.to_s
    if n.end_with?("=")
      @h[n.chomp("=")] = args.first
    elsif n.end_with?("!")
      @h.delete(n.chomp("!"))
    elsif @h.key?(n)
      @h[n]
    else
      super
    end
  end
  def respond_to_missing?(name, all = false) = name.to_s.end_with?("=", "!") || @h.key?(name.to_s) || super
  def to_h = @h
end
b = Bag.new
b.color = "red"
b.size = 3
p b.color, b.to_h
b.size!
p b.to_h
b.public_send(:weight=, 9)
p b.weight, b.to_h
class Holder
  attr_reader :bag
  def initialize = @bag = Bag.new
  def fill
    @bag.top = 1
    self
  end
end
p Holder.new.fill.bag.to_h
begin
  b.nothing
rescue NoMethodError => e
  puts e.message
end
