# a module's initialize between a class's own and its superclass's
module Sized
  def initialize(size: 1, **rest) = super(**rest)
end

module Counted
  def initialize(*args, **rest, &block)
    super
    @count = args.size + rest.size
  end
end

class Base
  attr_reader :name, :count

  def initialize(name:, **) = @name = name
end

class Middle < Base
  include Sized

  def initialize(**opts) = super
end

class Leaf < Middle
  def initialize(kind:, **more)
    super(**more)
    @kind = kind
  end
end

class Plain < Base
  include Sized
end

class Both < Base
  include Sized
  include Counted

  def initialize(**opts)
    super
    @done = true
  end
end

class Given < Base
  include Sized

  def initialize(**opts)
    super(**opts)
    yield self if block_given?
  end
end

[Middle.new(name: "m"), Leaf.new(kind: 1, name: "n"), Plain.new(name: "p", size: 2), Both.new(name: "b", size: 3), Given.new(name: "g") { |g| p g.name }].each do |o|
  p o.class, o.name, o.count, o.instance_variables.sort
end
