# A change through an element of an attribute, in a branch or a loop, is there after it
class C1; attr_accessor :h, :k; def initialize = @h = {a: [], b: +"x"}
  def go(x)
    if x
      self.h[:a] << 1
      h[:a] << 2
    end
    h[:b] << "y" << "z" unless x.nil?
    @k = C2.new
    @k.l[0] << 5 if x
    [@h, @k.l]
  end
end
class C2; attr_reader :l; def initialize = @l = [[]]; end
c = C1.new
if c.h.size == 2
  c.h[:a] << 1
end
c.h[:b] << "y" unless c.h.empty?
p c.h
c.h[:n] = 5 if c
c.h[:a].clear if c
p c.h
i = 0
while i < 3
  c.h[:a] << i
  i += 1
end
p c.h
case i when 3 then c.h[:a].concat([9, 9]) end
begin; c.h[:a].push(7); rescue; end
i == 3 && c.h[:a] << 8
c.h[:a].pop if c.h[:a].last == 8
p c.h
S = Struct.new(:l)
s = S.new([[], []])
s.l[0] << 1 if s
s.l[1].push(4) while s.l[1].size < 2
p s.l
p C1.new.go(1)
