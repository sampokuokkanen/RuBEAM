# attr_accessor in class_eval'd text, a setter that the same text calls, and methods a
# module gets that classes extend
class Box; end
module Made; end
%i[size name].each do |n|
  [Box, Made].each do |m|
    m.class_eval <<~RUBY, __FILE__, __LINE__ + 1
      attr_writer :#{n}
      def #{n}_twice = [@#{n}, @#{n}]
      attr_reader "#{n}"
      private attr_accessor :secret_#{n}
      def reveal_#{n}(x)
        self.secret_#{n} = x
        secret_#{n}
      end
    RUBY
  end
end
class Holds
  include Made
end
[Box.new, Holds.new].each do |b|
  b.size = 3
  b.name = "n"
  p b.size, b.name_twice, b.reveal_name(5), b.respond_to?(:secret_name)
end
class Crate; end
["a"].each do |n|
  Crate.class_eval <<~RUBY, __FILE__, __LINE__ + 1
    def sec_#{n}=(v)
      @sec = v
    end
    def reveal_#{n}(x)
      self.sec_#{n} = x
      @sec
    end
  RUBY
end
b = Crate.new
p b.reveal_a(5)
module CM
  def plain = 1
end
%i[one two].each do |n|
  CM.class_eval <<~RUBY, __FILE__, __LINE__ + 1
    def #{n}
      @#{n}
    end
    def #{n}=(v)
      @#{n} = v
    end
  RUBY
end
module Hook
  def self.included(base) = base.extend(CM)
end
class A
  extend CM
end
class B
  include Hook
end
class C < B; end
[A, B, C].each do |k|
  p k.plain, k.respond_to?(:one)
  k.one = 5
  p k.one, k.two
end
A.two = :x
p A.two, B.two
