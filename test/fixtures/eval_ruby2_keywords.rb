# methods from text, with ruby2_keywords behind the check old Rubies need
class Real
  def call(*args, **opts, &block) = [args, opts, block&.call]
  def scan(*args) = yield(args)
end
class Pooled
  %w(call other).each do |name|
    class_eval <<~RUBY, __FILE__, __LINE__ + 1
      def #{name}(*args, &block)
        with { |r| r.call(*args, &block) }
      end
      ruby2_keywords :#{name} if respond_to?(:ruby2_keywords, true)
    RUBY
  end
  class_eval <<~RUBY, __FILE__, __LINE__ + 1
    def scan(*args, &block)
      unless block_given?
        return to_enum(__callee__, *args)
      end
      with { |r| r.scan(*args, &block) }
    end
    ruby2_keywords :scan if respond_to?(:ruby2_keywords, true)
  RUBY
  def with = yield(Real.new)
end
x = Pooled.new
p x.call(1, 2), x.other("GET", "k") { 5 }, x.scan(3) { |a| a }
p x.call(1, a: 2)
