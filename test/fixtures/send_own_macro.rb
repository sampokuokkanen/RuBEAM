# A class with a `send` of its own, made by a macro: `x.send(:now)` is that
class Post1
  def self.mk(n) = define_method(n) { |x| [:dyn, x] }
  mk(:send)
  def now = :now
end
p Post1.new.send(:now)
