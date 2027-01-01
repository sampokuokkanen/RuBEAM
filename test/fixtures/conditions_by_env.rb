# Conditions that ask ENV, and those about Ruby where a class has a RUBY_VERSION of its own: each asked where it stands
ENV["REVIEW_X"] = "b"
if ENV["REVIEW_X"] == "b"
  puts "taken"
else
  puts "wrong"
end
module Kit
  if ENV["REVIEW_X"] == "b"
    path = "x"
  else
    path = "y"
  end
  P = path
end
p Kit::P
class Older
  RUBY_VERSION = "0"
  def self.v = RUBY_VERSION >= "3" ? 1 : 2
end
class Under < Older
  V = RUBY_VERSION
  if RUBY_VERSION >= "3"
    def f = :new
  else
    def f = :old
  end
end
class Versions
  if RUBY_VERSION >= "3"
    def f(a) = a
  else
    def f = 0
  end
end
p Versions.new.f(2), Older.v, Under::V, Under.new.f
class A
  def f = 1
  if ENV["HOME"]
    if RUBY_ENGINE == "jruby"
      def f(x) = x
    end
  end
end
p A.new.f
