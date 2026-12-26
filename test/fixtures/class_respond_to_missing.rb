# respond_to_missing? of a class itself is asked, as an object's is
class A
  class << self
    def respond_to_missing?(n, _) = n == :foo || super
    def method_missing(n, *a) = n == :foo ? 1 : super
  end
end
class B
  class << self
    private
      def respond_to_missing?(n, _) = n == :foo || super
  end
end
class C
  def self.respond_to_missing?(n, priv = false) = n == :foo || super
end
class D < A; end
p A.respond_to?(:foo), A.respond_to?(:bar), B.respond_to?(:foo), C.respond_to?(:foo), D.respond_to?(:foo), D.respond_to?(:new)
x = [A, B][0]
p x.respond_to?(:foo), x.foo, A.method(:foo).call
