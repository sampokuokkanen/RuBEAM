# locals assigned within a statement of a class body, read further down
class Body
  x = 1
  if ENV["HOME"]
    x = 2
    y = 3
  end
  p x, y
  A1 = (z = 5) + 1
  p z
  p [(v = 7), 1].size, v
  [1, 2].each { |i| x += i }
  p x
  i = 0
  while i < 3
    i += 1
  end
  p i
  q = case i
      when 3 then w = :three
      else w = :no
      end
  p q, w
  begin
    r = Integer("x")
  rescue ArgumentError
    r = 0
  end
  p r
  @made = (made = 3; made + 1)
  p @made, made
  %w[a b].each { |n| n += "x"; last = n }
  define_method(:g) { w }
  B1 = w
end
p Body.new.g, Body::B1, Body::A1
class Memo
  @size ||= (base = 3; base + 1)
  p @size, base
  def self.twice
    @twice ||= (two = 2; two * 2)
    [@twice, two]
  end
end
p Memo.twice, Memo.twice
# assigned in a statement and again after it, or read only in it
class Again
  if ENV["HOME"]
    path = "x"
    puts path
  end
  path = "y"
  puts path
  total = 0
  [1, 2].each { |i| total += i }
  puts total
  total = 7
  f = 0
  if ENV["HOME"]
    f = 2
    puts f
  end
  g = 1 if total == 7 && (f = 3)
  puts f, g, total
end
# and a constant set in the same statement
class WithConstants
  opts = { a: 1 }
  if ENV["HOME"]
    opts = opts.merge(b: 2)
    OPTS = opts
    size = OPTS.size
  end
  if ENV["RUBEAM_NOT_SET"]
    size = 0
    NEVER = 1
  end
  SIZE = size
  p opts, const_defined?(:SIZE)
  def sizes = [OPTS, SIZE]
end
p WithConstants.new.sizes
