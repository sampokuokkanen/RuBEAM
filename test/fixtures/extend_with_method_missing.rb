# extend on an object whose class has a method_missing that changes it
module Loud
  def shout(x) = "#{x}!"
end

class Cast
  def initialize = @asked = []

  def method_missing(name, *args)
    return super unless name.end_with?("?")
    @asked += [name]
    @asked.size
  end

  def respond_to_missing?(name, priv = false) = name.end_with?("?") || super
end

cast = Cast.new
cast.extend(Loud)
p cast.shout("a"), cast.on?, cast.is_a?(Loud), Cast.new.respond_to?(:shout)

begin
  cast.off
rescue NoMethodError => e
  p e.class, e.name
end
