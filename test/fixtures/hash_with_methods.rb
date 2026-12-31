# What a gem does with a Hash of its own: aliases of the core methods, method_missing
module HH
  class Hash < ::Hash
    def mid = 1
  end
  class Mash < Hash
    class << self
      alias [] new
      def mm(*) = 1
    end
    alias regular_reader []
    alias regular_writer []=
    def custom(k) = regular_reader(k.to_s)
    def cw(k, v) = regular_writer(k.to_s, v)
    alias [] custom
    alias []= cw
    def respond_to_missing?(n, *a) = n.end_with?("x") || super
    def method_missing(n, *a) = (puts "missing #{n}"; n.end_with?("x") ? 5 : super)
  end
end
m = HH::Mash.new
m[:a] = 1
p m[:a], m.respond_to?(:foo), m.respond_to?(:fox), m.fox
class NoRtm
  def method_missing(n, *a) = (puts "missing #{n}"; 1)
end
p NoRtm.new.respond_to?(:foo), NoRtm.new.foo
class NoRtm2 < Hash
  def method_missing(n, *a) = (puts "missing #{n}"; 1)
end
p NoRtm2.new.respond_to?(:foo), NoRtm2.new.foo
class Pair2 < Array
  class << self
    alias of new
    alias [] new
  end
  alias at_index []
  def [](i) = at_index(i.to_i)
end
p Pair2[2, 0]["1"], Pair2.of(1, 5).at_index(0)
class Loud < String
  def method_missing(n, *a) = n == :shout ? upcase + "!" : super
  def respond_to_missing?(n, priv = false) = n == :shout || super
end
l = Loud.new("hi")
p l.shout, l.respond_to?(:shout), l.respond_to?(:other)
begin
  l.other
rescue NoMethodError => e
  puts e.message
end
