module Del
  def each(&b) = records.each(&b)
end
class Rel
  include Enumerable
  include Del
  def records = [3, 1, 2]
  def method_missing(n, *a)
    n == :foo ? 1 : super
  end
  def map!(x) = @x = x
  def respond_to_missing?(n, *) = n == :foo
end
r = Rel.new
p r.map { |x| x + 1 }, r.sort, r.foo, r.include?(3), r.first, r.to_a, r.min_by { |x| -x }
begin
  r.bar
rescue NoMethodError => e
  puts e.message[0, 30]
end
