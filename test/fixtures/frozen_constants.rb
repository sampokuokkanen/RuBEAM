# frozen_string_literal: true

# A constant's string is frozen, and stays as it is
module Words
  SEP = ""
  NAME = "abc"
  LIST = []
  def self.add(x) = SEP << x
  def self.up = NAME.upcase!
  def self.list(x) = LIST << x
end
begin; Words.add("x"); rescue FrozenError; puts "frozen"; end
begin; Words.up; rescue FrozenError; puts "frozen"; end
Words.list(1)
p Words::SEP, Words::NAME, Words::LIST
