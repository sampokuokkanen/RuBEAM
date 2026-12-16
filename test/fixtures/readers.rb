module Pred
  def pub = 1
  private
    def unb?(v) = v
end
class N
  include Pred
  def a = 1
  private def b = 2
  def c = 3
  private :c
  protected
  def d = 4
  public
  def e = 5
end
class N2 < N; def b = 3; end
n = N.new
p %i(pub unb? a b c d e zz).map { |m| n.respond_to?(m) }, n.respond_to?(:b, true), N2.new.respond_to?(:b), n.respond_to?("unb?")
module RdM; end
class Src; attr_accessor :right; def initialize = @right = []; end
class Man
  def initialize = @s = Src.new
  def js = @s.right
  # (more than a store: changing what js returned must not call it)
  def js=(v)
    puts "js="
    @s.right = v
  end
  def show = p(@s.right)
end
def fill(list, x)
  list.concat([x])
  list
end
m = Man.new
m.js = [1]
m.js.each { |x| p x }
m.js.map { |x| x }
m.show
class SP
  def initialize; @cache = Hash.new { |h, pid| h[pid] = {} }; end
  def set(k, v) = cache[k] = v
  def get(k) = cache[k]
  def clear
    cache.each_value { |s| p s }
    cache.clear
  end
  def len = cache.length
  private def cache = @cache[Process.pid]
end
s = SP.new
s.clear
s.set(1, :x); s.set(2, :y)
p s.get(1), s.len
s.clear
p s.len
class Bdg; attr_reader :a; def exp?; @a = (@a || 0) + 1; @a > 1; end; end
class Int; attr_accessor :b; def nx; puts "nx"; Bdg.new; end; end
i = Int.new
p i.b&.exp?, (i.b&.exp? && 1), i.nx&.exp?
i.b = Bdg.new
i.b&.exp?
p i.b&.exp?, i.b.a
