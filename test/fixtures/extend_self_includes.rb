# `extend self`: the methods a module includes are its own too
module Loader
  def load(x) = "#{format}:#{_load(x)}"
  def describe = "loader #{format}"
  private def hidden = 1
end
module Deeper
  def deep = :deep
end
module Both
  include Deeper
  def both = [deep, name]
end
module Json
  include Loader
  include Both
  extend self
  def format = :json
  def _load(x) = x.upcase
end
module Late
  extend self
  include Loader
  def format = :late
  def _load(x) = x
  def describe = "own, #{super}"
end
p Json.load("a"), Json.describe, Json.deep, Json.both
p Late.load("b"), Late.describe
p Json.respond_to?(:load), Json.is_a?(Loader), Loader === Json
# such a module is still a module to include
module JsonToo
  include Json
  extend self
  def format = :"#{super}_too"
  private def _load(x) = "<#{super}>"
end
class Reader
  include Json
  def format = :reader
end
module Counter
  extend self
  attr_accessor :count
  def step = self.count = (count || 0) + 1
  alias bump step
  alias_method :up, :step
  def self.only = "only"
  def only = "instance"
end
p JsonToo.load("c"), JsonToo.describe
p Reader.new.load("d"), Reader.new.describe
Counter.step
Counter.bump
p Counter.up, Counter.count, Counter.only
class Plain
  extend Loader
  def self.format = :plain
  def self._load(x) = x
end
class Sub < Plain; end
p Plain.is_a?(Loader), Sub.is_a?(Loader), Plain.new.is_a?(Loader), Reader.is_a?(Loader), Plain.load(1)
# defined?(@x) in a block another method runs with the module as self
module Runner
  def self.on(x, &b) = x.instance_eval(&b)
end
module Memo
  extend self
  def ready?
    return @ready if defined?(@ready)
    Runner.on(self) do
      next @ready if defined?(@ready)
      raise LoadError if kind == :memo
      @ready = true
    rescue LoadError
      @ready = false
    end
  end
  def kind = :memo
end
p Memo.ready?, Memo.ready?
