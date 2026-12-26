class Page
  class << self
    attr_accessor :prefix
  end

  def initialize(name) = @name = name
  def name = "#{self.class.prefix}:#{@name}"
end
