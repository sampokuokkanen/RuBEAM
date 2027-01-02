# Random.new(seed) gives Ruby's numbers, and shuffle and sample choose as Ruby's do
[42, 0, 1, -7, 2**31, 2**32, 2**32 + 5, 2**33 + 1, 0xdeadbeefcafebabe, 2**200 + 3, 3.9].each do |seed|
  r = Random.new(seed)
  p r.seed, r.rand, r.rand(10), r.rand(1..6), r.rand(2**40), r.rand(2**64), r.rand(2**100), r.rand(1.5), r.rand(1.0..2.0), r.rand(1.0...2.0), r.bytes(7), r.random_number
end
r = Random.new(5)
p 2000.times.sum { r.rand(1000) }, r.rand(1), r.rand(7...7 + 2**32), r.rand(2**32), r.rand(2**62 + 1), r.rand(2**63)
long = Random.new((2**32)**700 / 3)
p long.rand(100)
a = Random.new(9)
b = a
a.rand
p a == b, a.rand == Random.new(9).tap(&:rand).rand
c = a.dup
p c == a, c.rand == a.rand, Random.new(9) == Random.new(9), Random.new(9) == Random.new(8), Random.new(9) == 9
list = (1..40).to_a
p list.shuffle(random: Random.new(1)), [7].shuffle(random: Random.new(1)), [].shuffle(random: Random.new(1))
[0, 1, 2, 3, 4, 10, 16, 17, 30, 40, 99].each { |n| p list.sample(n, random: Random.new(3)) }
p list.sample(random: Random.new(1)), [5].sample(random: Random.new(1)), [].sample(2, random: Random.new(1))
[0, -3, -1.5, nil, 3..1, 2...2, 2.0..1.0, "x"].each do |n|
  p Random.new(1).rand(n)
rescue ArgumentError, TypeError => e
  puts "#{e.class}: #{e.message}"
end
p Random.new(1).random_number(0), Random.new(1).random_number(-3), Random.new(1).random_number(3..1), Random.new(1).random_number(3)
begin
  Random.new(1).rand(1..)
rescue Errno::EDOM => e
  puts e.message
end
begin
  Random.new("x")
rescue TypeError, ArgumentError => e
  puts "refused"
end
p Random.new(1).inspect.start_with?("#<Random")
p [2**64, 2**64 + 9, 2**96 - 1, 2**96].map { |s| Random.new(s).rand(1000) }

# without a seed it has one all the same
r = Random.new
p r.seed.class, Random.new(r.seed).rand == r.rand
def why
  p yield
rescue => e
  p e.class, e.message
end
why { Random.new(nil) }
why { Random.new("42") }
why { Random.new(42.7).seed }
why { Random.new(7).rand(Float::NAN) }
why { Random.new(7).rand(Float::INFINITY) }
why { Random.new(7).rand(-1) }
p Random.new(5) == Random.new(5), Random.new(5) == Random.new(6), Random.new.random_number(5) < 5
# a subclass whose initialize doesn't call Random's
class Dice < Random
  def initialize = @rolls = 0
  def roll = rand(1..6).between?(1, 6)
end
p Dice.new.roll, Dice.new.rand.between?(0, 1), Dice.new.bytes(3).bytesize
p Dice.new.dup.rand(3).class, Dice.new.seed.class
# (it has a seed all the same)
d = Dice.new
p d.seed == d.seed, d == d, d.dup == d, Dice.new == Dice.new
class Odd; def to_int = "x"; end
why { Random.new(Odd.new) }
why { Random.new(3).bytes(-1) }
why { Random.bytes(-1) }
why { Math.ldexp(1.0, 1e30) }
why { Math.ldexp(1.0, -1.5e19) }
why { Math.ldexp(1.0, 3.9) }
# (and a @seed of its own)
class Die < Random
  def initialize(seed) = (@seed = seed)
  def mine = @seed
end
d = Die.new(5)
p d.mine, d.seed == 5, d.rand(1), Random.allocate.rand(3).class, Random.allocate.bytes(2).bytesize
# sizes that aren't Integers
class Unseeded < Random
  def initialize = nil
end
p Unseeded.new.bytes(-0.5)
[-1.5, -1, "a", nil].each { |n| p((Unseeded.new.bytes(n) rescue "error"), (Random.new(1).bytes(n) rescue "error")) }
p Random.new(1).bytes(2.9).size
