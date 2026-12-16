class T
  include Enumerable
  def each(&b) = [1, 2].each(&b)
end
class A
  attr_reader :w, :names
  def initialize(t, f)
    @w = {}
    @names = []
    @t = t
    go(f)
  end
  def tree = @t
  def go(f)
    tree.each do |n|
      if n == 1
        names << n
      elsif n == 2
        if f != false
          w[n] ||= /x/
        end
      end
    end
  end
  def plain
    w[:a] ||= 1
    w[:c] = 3
    w
  end
end
a = A.new(T.new, true)
p a.w, a.names
p a.plain
p a.w
opts = a.w.merge!({ z: 1 })
p opts
class B
  attr_reader :h
  def initialize = @h = { a: 1, n: 5 }
  def go
    h[:a] &&= 2
    h[:b] &&= 3
    h[:n] += 1
    @h[:z] &&= 1
    @h[:n] &&= @h[:n] * 2
    h
  end
end
x = { q: 1 }
x[:q] &&= 7
x[:r] &&= 8
p B.new.go, x
class Keys
  attr_reader :h
  def initialize = (@h = {}; @n = 0)
  def k = "k#{@n += 1}"
  def go
    h[k.to_sym] ||= 1
    h[k.to_sym] ||= 2
    %w(a b a).each { |s| h[s.upcase] ||= []; h[s.upcase] <<= 1 rescue h[s.upcase] += [1] }
    h
  end
end
p Keys.new.go
