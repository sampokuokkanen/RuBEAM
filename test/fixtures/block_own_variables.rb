# a variable first assigned in a block is the block's, also in a loop or a branch
class T
def a
  if true
    l = ->(c) { body = "b"; body += c; body }
  end
  l.call("x")
end
def b
  i = 0
  while i < 2
    i += 1
    l = ->(c) { body = "b"; body += c; body }
  end
  l.call("x")
end
def c
  r = []
  i = 0
  while i < 2
    i += 1
    r << [1, 2].map { |x| y = x; y += i; y }
  end
  r
end
def d
  i = 0
  while i < 2
    i += 1
    [1, 2].each { |x| z = z.to_i + x; i += z if z > 5 }
  end
  defined?(z).inspect
end
def e
  case 1
  when 1 then f = proc { q = 1; q += 1; q }
  end
  f.call
end
def f
  begin
    g = proc { q = 1; q += 1; q }
  rescue
  end
  [g.call, g.call]
end
def g
  i = 0
  out = []
  while i < 2
    i += 1
    l = -> { v = 1; v += i; v }
    v = 10
    out << l.call << v
  end
  out
end
end
%i[a b c d e f g].each { |m| puts "#{m} #{T.new.send(m).inspect}" }
Thread.new do
  [1].each do |s|
    t = Thread.new(s) do |c|
      i = 0
      while (line = (i += 1) < 3 ? "x" : nil)
        body = "b#{i}"
        text = "#{line} #{body}"
      end
      1
    end
    p t.value
  end
end.join
Thread.new do
  i = 0
  while i < 2
    i += 1
    t = Thread.new(i) do |c|
      body = "b"
      body
    end
    p t.value
  end
end.join
def m
  i = 0
  while i < 2
    i += 1
    l = ->(c) do
      j = 0
      while j < 2
        j += 1
        body = "b#{c}"
      end
      body
    end
    p l.call(i)
  end
end
m
