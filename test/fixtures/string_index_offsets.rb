# where index and rindex start: before, after and at the end, negative, and an object with to_int
class At
  def initialize(n) = @n = n
  def to_int = @n
end
s = "RWOéRW"
[0, 1, 4, 5, 6, 7, -1, -2, -6, -7].each do |n|
  p [n, s.index(/R./, n), s.index("R", n), s.index(//, n), s.rindex(/R/, n), s.rindex("R", n)]
end
p s.index(/R./, At.new(1)), s.rindex(/R/, At.new(3)), s.rindex("R", At.new(3)), s.index("R", At.new(1))
p s.index(/zz/, 9), $~
