# Warning for RuBEAM, loaded by a program that names it. The categories are the
# process's, as in Ruby: set them while the program starts, not in a request.
module Warning
  @enabled = { deprecated: false, experimental: true, performance: false, strict_unused_block: false }

  def self.categories = @enabled.keys

  def self.[](category)
    __check(category)
    @enabled[category]
  end

  def self.[]=(category, value)
    __check(category)
    on = value ? true : false
    @enabled = @enabled.merge(category => on) if @enabled[category] != on
    value
  end

  def self.__check(category) # :nodoc:
    raise TypeError, "wrong argument type #{category.class} (expected Symbol)" unless category.is_a?(Symbol)
    raise ArgumentError, "unknown category: #{category}" unless @enabled.key?(category)
  end

  # (an instance method Warning extends itself with, as in Ruby: `def Warning.warn`
  # can call super)
  def warn(message, category: nil)
    raise TypeError, "wrong argument type #{message.class} (expected String)" unless message.is_a?(String)
    return nil unless category.nil? || Warning[category]
    $stderr.write(message)
    nil
  end
  extend self
end
