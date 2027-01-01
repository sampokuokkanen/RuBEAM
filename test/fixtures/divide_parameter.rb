def par(y, z) = y /z
def opt(y = 6, z: 2)
  y /z
end
def key(y:, z: 2) = y /z
def text(s) = s.scan /b/
def puts2(x) = x
def block(xs)
  q = 2
  xs.map { |x| x + 4 /q }
end
p par(6, 3), opt, opt(8, z: 4), key(y: 9, z: 3), text("abab"), block([1])
p((puts2 /a/).class)
