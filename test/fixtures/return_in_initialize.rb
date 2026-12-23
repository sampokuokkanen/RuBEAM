class A
  attr_reader :a, :b
  def initialize(k, xs = [1, 2])
    @a = 1
    return if k == 1
    return set(5) if k == 2
    return nil unless k != 3
    xs.each { |x| return if x == 2 && k == 4 }
    if k == 5
      @b = 9
      return @b
    end
    [3].map { |x| @b = x; return x if k == 6; x }
    begin
      @b = 10
      return set(11) if k == 7
    ensure
      @a = 100
    end
    @b = 7
  end
  def set(x)
    @b = x
  end
end
(1..8).each { |k| s = A.new(k); p [k, s.class, s.a, s.b] }
