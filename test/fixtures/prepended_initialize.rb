module Cached
  def initialize(...)
    super
    @log = [:cached]
  end

  def read(k) = [:cached, super]
end
class Store
  attr_reader :opts, :log
  def initialize(opts) = @opts = opts
  def read(k) = k
end
class Memory < Store
  prepend Cached
  def initialize(opts = nil)
    opts ||= {}
    opts[:size] ||= 3
    super(opts)
    @data = {}
  end

  def read(k) = [@data.size, super]
end
m = Memory.new
p m.opts, m.log, m.read(1), Memory.new({ size: 9 }).opts
