module A
  T = {}
  pre = ["a", "b"]
  if RUBY_VERSION < "2.0"
    pre.each { |t| T[t] = 1 }
  else
    pre.each { |t| T[t] = 2 }
  end
end
class B
  T = {}
  pre = ["a", "b"]
  if RUBY_VERSION < "2.0"
    pre.each { |t| T[t] = 1 }
  else
    pre.each { |t| T[t] = 2 }
  end
  module In
    T = {}
    pre = ["a", "b"]
    pre.each { |t| T[t] = 2 }
  end
  module In2
    pre = ["a", "b"]
    T = {}
    T[1] = 1 if RUBY_VERSION > "3"
    pre.each { |t| T[t] = 2 }
  end
end
p A::T, B::T, B::In::T, B::In2::T
class Src
  module Private
    TABLE = {}
    pre = ["a", "b", "<"]
    if RUBY_VERSION < "2.0"
      pre.each do |t|
        TABLE[t] = /#{Regexp.escape(t)}/
      end
    else
      pre.each do |t|
        TABLE[t] = t
      end
    end
    TABLE.freeze
  end
  private_constant :Private
  def t = Private::TABLE
end
p Src.new.t
