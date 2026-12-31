# A constant set in a condition, or another statement, of a class's body is that class's
class Header
  if Gem::Version.new("3.2") < Gem::Version.new("3")
    VARY = "Vary"
  else
    VARY = "vary"
  end
  def self.vary = VARY
  def to_h = { VARY => VARY.size }
end
p Header::VARY, Header.vary, Header.new.to_h, Header.const_defined?(:VARY), Object.const_defined?(:VARY)

class Kinds
  private
    def one = 1

    unless RUBY_VERSION < "3"
      NEW = [1, 2].map { |x| x * 2 }
    end
    begin
      TRIED = Integer("x")
    rescue ArgumentError
      TRIED = :no_number
    end
    LATE = 5 if NEW.size > 1
end
p Kinds::NEW, Kinds::TRIED, Kinds::LATE
class Kinds
  def sum = NEW.sum + LATE
end
p Kinds.new.sum

module Outer
  VARY = "outer"
  class Inner
    if Outer::VARY == "outer"
      NAME = "in #{Outer::VARY}"
      VARY = "inner"
    end
    def self.both = [NAME, VARY, Outer::VARY]
  end
  if Inner.both.size == 3
    COUNT = 3
  end
  def self.count = COUNT
end
p Outer::Inner.both, Outer.count, Outer::COUNT

class Below < Header
  def self.up = VARY
end
p Below.up, Below::VARY
