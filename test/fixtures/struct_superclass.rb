# Struct and Data are classes like others: a value, a superclass, a Hash key, in `when`
p Struct
S = Struct.new(:a)
p S.superclass, S.new(1).is_a?(Struct), Struct === S.new(1)
h = { Struct => 1 }
p h[S.superclass]
case S.new(2)
when Struct then p :struct
end
p S.ancestors.include?(Struct), S < Struct
Pt = Data.define(:x, :y)
p Pt.superclass, Pt.new(x: 1, y: 2).is_a?(Data), Pt.new(x: 1, y: 2).is_a?(Struct), Data
class Named < Struct.new(:n)
  def hi = "hi #{n}"
end
p Named.new("a").hi, Named.new("a").is_a?(Struct), Named.new("a") == Named.new("a"), Named.new("b")
def kind(v) = case v when Struct then :struct when Data then :data when Hash then :hash else :other end
p kind(S.new(1)), kind(Pt.new(x: 1, y: 2)), kind({}), kind(1)
p S.new(1).to_h, S.new([1, 2]).a, S.members
p S.new(1).respond_to?(:each), S.name, S.class
