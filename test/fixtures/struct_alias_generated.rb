# An alias of a member's or a Struct's own method, above the class's own one.
R = Struct.new(:a, :b) do
  alias_method :member_get, :[]
  private :member_get
  alias_method :member_set, :[]=
  private :member_set
  alias old_a a
  alias to_list to_a
  def a = [old_a]
  remove_method :b=
  def b=(v)
    member_set(:b, v)
  end
  def [](k) = "own #{k} #{member_get(k)}"
  def []=(k, v)
    self.b = [k, v]
  end
end
r = R.new(1, 2)
r.b = 5
p r.a, r.b, r[:b], r.to_list
r[:z] = 3
p r.b
begin; r.member_set(:a, 1); rescue NoMethodError => e; puts e.message[0, 40]; end
D = Data.define(:x) do
  alias raw x
  def x = raw * 2
end
p D.new(x: 2).x
