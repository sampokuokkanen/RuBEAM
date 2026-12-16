class D
  attr_reader :l
  def initialize = @l = []
  def add(x) = @l << x
  def scope(n)
    add("s#{n}")
    yield
  end
end
def run(d, &b)
  d.instance_exec(&b)
  d
end
d = D.new
d.instance_exec { add 0; %w(a b).each { |x| add x } }
p d.l
d.instance_exec { 2.times { |i| add i } }
p d.l
d.instance_exec { scope(1) { add :in } }
p d.l
d.instance_exec { [1].map { |x| add x; [2].each { |y| add y } } }
p d.l
d.instance_exec { i = 0; while i < 2; add i; i += 1; end; add(:e) if i == 2 }
p d.l
e = run(D.new) { %w(q).each { |x| add x }; 2.times { |i| scope(i) { add :n } } }
p e.l
