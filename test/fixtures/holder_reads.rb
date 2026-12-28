# A holder's methods change its state, not the handle, so they don't count as changing
# their receiver (RuBEAM.Mutation). Methods of the same names in value classes still do.
require "rubeam/holder"

module Titled
  def title = @title ||= "made #{@n}"
  def rename(to)
    @title = to
    self
  end
  def bump = @n += 1
  def each_step
    yield 1
    yield 2
    @n
  end
  def steps = each_step { |i| @n += i }
end

class Shared
  include RuBEAM::Holder
  include Titled
  attr_accessor :n, :list
  def initialize(n)
    @n = n
    @list = []
  end
  def add(x)
    @list << x
    bump
    @list.size
  end
  def stop_early = each_step { |i| @n += 10; break i }
  def take(into) = into << @n
end

class SharedChild < Shared
  def bump = super + 100
  def title = super.upcase
end

class Value
  include Titled
  attr_accessor :n, :list
  def initialize(n)
    @n = n
    @list = []
  end
  def add(x)
    @list << x
    bump
    @list.size
  end
end

# holds both, and calls the same names on them
class Pair
  attr_reader :shared, :value
  def initialize(shared, value)
    @shared = shared
    @value = value
  end
  def add(x) = [@shared.add(x), @value.add(x)]
  def titles = [@shared.title, @value.title]
end

[Shared.new(1), SharedChild.new(1), Value.new(1)].each do |o|
  p [o.title, o.bump, o.n, o.steps, o.n, o.add(:a), o.add(:b), o.list, o.n]
  o.rename("x")
  p [o.title, o.rename("y").title, o.title]
end

s = Shared.new(5)
p [s.stop_early, s.n]
got = []
s.take(got)
s.take(got)
p got

pair = Pair.new(s, Value.new(7))
p pair.add(1), pair.add(2), pair.titles
p [s.list, s.n, pair.shared.n, pair.value.list, pair.value.n]
[s, pair.value].map { |o| o.bump }.then { |r| p r }
p s.n, s.title
s.list << 9
s.n += 1
p s.list, s.n, pair.shared.list

# writes to what its own variables hold, in methods whose names change nothing elsewhere
module Counted
  def tally(k) = @counts[k] += 1
  def remember(k) = @seen[k] ||= "seen #{k}"
  def note_down(x)
    @log << x
    @inner.level = x
    @first_note ||= x
    [1, 2].each { |i| @log << i if x == 1 }
    @log.size
  end
  def initialize_dup(other)
    @log = other.log.dup
    super
    @copied = true
  end
end

module Louder
  def note_down(x)
    @loud = true
    super(x * 10) + 1000
  end
  def initialize_dup(other)
    super
    @loud = "copy"
  end
end

class Inner
  attr_accessor :level
end

class Book
  include RuBEAM::Holder
  include Counted
  include Louder
  attr_reader :counts, :seen, :log, :inner, :first_note, :loud, :copied
  def initialize
    @counts = Hash.new(0)
    @seen = {}
    @log = []
    @inner = Inner.new
  end
end

class LoudBook < Book
  def note_down(x)
    r = super
    @log << "loud"
    r
  end
  def initialize_dup(other)
    super
    @seen = { "dup" => true }
  end
end

[Book.new, LoudBook.new].each do |b|
  p b.tally(:a), b.tally(:a), b.remember(:x), b.note_down(1), b.note_down(2)
  p [b.counts, b.seen, b.log, b.inner.level, b.first_note, b.loud, b.copied]
  c = b.dup
  c.note_down(3)
  p [c.log, c.loud, c.copied, c.seen, c.first_note]
  p [b.log, b.loud, b.copied, b.seen]
end
