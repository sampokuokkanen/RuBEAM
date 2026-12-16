# state changed inside blocks passed through several yielding layers and super
class Pool
  def self.with_connection = yield(:conn)
  def self.level(x) = yield
  def self.transaction(&block)
    within(&block)
  end
  def self.within
    result = yield :t
    result
  end
end
module Saves
  def save!(**) = create_or_update || raise("no")
  def create_or_update(**)
    result = @new ? _create : false
    result != false
  end
  def _create
    @id = 7
    @new = false
    yield(self) if block_given?
    @id
  end
end
module Tx
  def save!(**) = with_tx { super }
  def with_tx
    self.class.with_connection do |c|
      c2 = self.class.level(1) do
        status = nil
        implicit(c) do
          @seen = true
          status = yield
        end
        status
      end
      c2
    end
  end
  def implicit(c, &block) = self.class.transaction(&block)
end
module Suppress
  def save!(**) = @off ? true : super
end
class Rec < Pool
  include Saves
  include Tx
  include Suppress
  attr_reader :id, :new, :seen
  def initialize = @new = true
end
r = Rec.new
p r.save!, r.id, r.new, r.seen

# the method changes self before, between and after its yields
class Steps
  attr_reader :log
  def initialize = @log = []
  def add(x) = @log += [x]
  def around
    add(:before)
    yield
    add(:middle)
    r = yield
    add(:after)
    r
  end
  def passed(&block)
    add(:in)
    around(&block)
    add(:out)
  end
  def called(&block)
    add(:c1)
    block.call
    add(:c2)
  end
  def elsewhere(&block)
    add(:e1)
    [1].each(&block)
    Other.run(&block)
    add(:e2)
  end
  def count = @log.size
  def unchanged
    yield
    @log.size
  end
  def with_arg
    @log += [:w]
    yield(@log.size)
  end
  def go
    around { add(:block) }
  end
  def go2 = passed { add(:p) }
  def go3 = called { add(:k) }
  def go4 = elsewhere { add(:x) }
  def go5 = unchanged { add(:y) }
  def go6 = with_arg { |n| add(n) }
  def go7
    n = 0
    around { n += 1; add(n) }
    n
  end
  def go8
    around { next add(:nx) }
    count
  end
end
module Other
  def self.run = yield
end
%i[go go2 go3 go4 go5 go6 go7 go8].each do |m|
  s = Steps.new
  r = s.send(m)
  puts "#{m}: #{r.inspect} #{s.log.inspect}"
end

# another object of the same class isn't the one the block belongs to
class Node
  attr_reader :name, :seen
  def initialize(n) = (@name = n; @seen = [])
  def visit(other, &block)
    @seen += [name]
    other ? other.visit(nil, &block) : yield
    @seen += [:done]
  end
  def start(other)
    visit(other) { @seen += ["by #{name}"] }
    @seen
  end
end
a = Node.new("a")
b = Node.new("b")
p a.start(b), a.seen
