class T
  def ext(e) = self
  def self.mk(body, e = nil)
    m =
      if body
        proc do
          s = T.new
          s = s.ext(e) if e
          s.class
        end
      else
        proc do |*a|
          s = T.new
          s
        end
      end
    define_singleton_method(:go, &m)
  end
  def self.mk2(body, e = nil)
    if body
      m = proc do
        s = T.new
        s = s.ext(e) if e
        s.class
      end
    end
    define_singleton_method(:go2, &m)
  end
end
T.mk(1)
p T.go
T.mk2(1)
p T.go2
def branch(a)
  r =
    if a
      [1, 2].map do |x|
        s = x
        s += 1
        s = s.to_s if s > 2
        s
      end
    else
      [3].map { |x| s = x * 2; s += 1; s }
    end
  r
end
p branch(true), branch(false)
