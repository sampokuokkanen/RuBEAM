# an object with a lock that a class keeps, made by one of its methods, is one for every thread
class Store
  def initialize(limit = 10)
    @limit = limit
    @lock = Mutex.new
    @data = {}
  end

  def fetch(key)
    @lock.synchronize { return @data[key] if @data.key?(key) }
    value = yield
    @lock.synchronize { @data[key] = value if @data.size < @limit }
    value
  end

  def size = @data.size
end

class Timed < Store
end

class App
  @early = Store.new(1)
  @@common = Timed.new

  class << self
    attr_reader :early

    def store = @store ||= Store.new(2)
    def timed = @timed = @timed || Timed.new
  end

  def self.common = @@common
  def self.named = @named ||= { a: Store.new }
end

module Tools
  extend self

  def store = @store ||= App::Store2.new
end

class App::Store2 < Store; end

{ early: -> { App.early }, store: -> { App.store }, timed: -> { App.timed }, common: -> { App.common }, tools: -> { Tools.store } }.each do |name, get|
  get.call
  3.times.map { |i| Thread.new { get.call.fetch(i) { i * 10 } } }.each(&:join)
  p name, get.call.size, Thread.new { get.call.size }.value
end
App.named[:a].fetch(:k) { 1 }
Thread.new { App.named[:a].fetch(:l) { 2 } }.join
p App.named[:a].size

# one of its own in an object stays that object's
class Holder
  def store = @store ||= Store.new
end
a, b = Holder.new, Holder.new
a.store.fetch(1) { 1 }
p b.store.size

# made by whichever thread comes first, once
class Late
  def self.made = @made ||= new
  def self.lock = @lock ||= Mutex.new
  def self.count = @count ||= 0
  def self.add = lock.synchronize { @count = count + 1 }
  def initialize
    @lock = Mutex.new
    @items = {}
  end
  def put(k) = @lock.synchronize { @items[k] = 1 }
  def size = @items.size
end
4.times.map { |i| Thread.new { 50.times { |j| Late.made.put([i, j]); Late.add } } }.each(&:join)
p Late.made.size, Late.count

# the constant that the name means there: App::Config isn't written in App, which has a Store too
module Apart
  class Store
    def fetch(k) = nil
  end
end
class Apart::Config
  def self.store = @store ||= Store.new
end
store = Apart::Config.store
Thread.new { store.fetch(1) { 2 } }.join
p store.size, Apart::Config.store.size
