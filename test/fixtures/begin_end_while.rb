# `begin … end while x` runs its body before it looks at x
def mk(i) = i < 3 ? "more#{i}" : [i]

class T
  def a
    n = 0
    res = catch(:r) {
      begin
        n += 1
        res = mk(n)
      end while res.is_a?(String)
      res << 1
      res
    }
    res
  end
  def b
    res = catch(:r) { res = [1]; res << 2; res }
    res
  end
  def c
    res = [0].map { |x| res = x + 1; res }
    res
  end
  def d
    catch(:r) {
      n = 0
      begin
        n += 1
        res = mk(n)
      end while res.is_a?(String)
      res
    }
  end
  def e
    n = 0
    res = catch(:r) {
      begin
        res = mk(5)
      end while false
      res
    }
    res
  end
  def f
    res = catch(:r) {
      begin
        x = 1
      rescue ArgumentError
      end
      begin
        res = mk(5)
        res.push(2)
      end while res.is_a?(String)
      res.push(3)
      res
    }
    res.push(4)
    yield res if block_given?
    res
  end
end
%i[a b c d e f].each { |m| begin; puts "#{m} #{T.new.send(m).inspect}"; rescue => e; puts "#{m} #{e.class} #{e.message}"; end }
def ma
  n = 0
  begin
    n += 1
    res = mk(n)
  end while res.is_a?(String)
  res
end
def mb
  n = 0
  while n < 3
    n += 1
    res = n
  end
  res
end
def mc = [1].each { n = 0; while n < 3; n += 1; res = n; end; return res }
def md = [1].map { n = 0; begin; n += 1; res = n; end while n < 3; res }
def me = [1].map { n = 0; begin; n += 1; res = n; end until n > 3; res }
def mf
  [1].map { n = 0; loop { n += 1; res = n; break if n > 2 }; n }
end
p ma, mb, mc, md, me, mf
n = 0
begin n += 1 end while false
p n
begin n += 1 end until true
p n
n += 1 while n < 2
p n
(n += 1) until true
p n
(begin; n += 1; end) while false
p n
out = []
i = 0
begin
  i += 1
  next if i == 2
  out << i
  break if i > 5
end while i < 4
p out, i
x = begin i += 1 end while false
p x, i
def early(n)
  begin
    n += 1
    return :big if n > 10
  end until n % 4 == 0
  n
end
p early(1), early(4), early(9)
begin
  begin
    i += 1
    raise "x" if i == 8
  rescue
    i = 100
  end
end while i < 50
p i
