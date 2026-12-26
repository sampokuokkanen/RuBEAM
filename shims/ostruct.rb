# OpenStruct for RuBEAM. The gem gives each object methods of its own as fields are
# set; classes are closed here, so fields are read and written by method_missing.
# A field named as a method every object has (`class`, `method`, `hash`) would still
# call that method: it raises, instead of answering something else than Ruby.
class OpenStruct
  VERSION = "0.6.3"

  def initialize(hash = nil)
    @table = {}
    hash.each_pair { |k, v| __set(k, v) } if hash
  end

  def __set(name, value) # :nodoc:
    name = name.to_sym
    if !@table.key?(name) && __hides?(name)
      raise NotImplementedError, "OpenStruct: a field named #{name} would hide ##{name}, which RuBEAM can't do: use another name, or a Hash"
    end
    @table[name] = value
  end

  # What every object has (Object.method_defined? sees only what Ruby code adds to
  # it). OpenStruct's own methods aren't here: in Ruby too they win over a field,
  # which [] still reads.
  EVERY_OBJECT = %i[
    class clone define_singleton_method display dup enum_for equal? extend frozen? instance_eval
    instance_exec instance_of? instance_variable_defined? instance_variable_get
    instance_variable_set instance_variables is_a? itself kind_of? method methods nil? object_id
    private_methods protected_methods public_method public_methods public_send
    remove_instance_variable send singleton_class singleton_method singleton_methods tap then
    to_enum yield_self
  ].freeze
  OWN = %i[to_s hash freeze respond_to? inspect eql? == [] []= to_h each_pair dig delete_field].freeze
  private_constant :EVERY_OBJECT, :OWN

  def __hides?(name) # :nodoc:
    EVERY_OBJECT.include?(name) || (Object.method_defined?(name) && !OWN.include?(name))
  end

  def [](name) = @table[name.to_sym]

  def []=(name, value)
    __set(name, value)
  end

  def method_missing(name, *args)
    if name.end_with?("=")
      raise ArgumentError, "wrong number of arguments (given #{args.length}, expected 1)" if args.length != 1
      __set(name.to_s.delete_suffix("="), args[0])
    elsif args.empty?
      @table[name]
    else
      raise NoMethodError, "undefined method '#{name}' for an instance of #{self.class}"
    end
  end

  def respond_to_missing?(name, include_private = false)
    @table.key?(name.to_s.delete_suffix("=").to_sym) || super
  end

  def to_h(&block) = block ? @table.to_h(&block) : @table

  def each_pair
    return @table.each_pair unless block_given?
    @table.each_pair { |pair| yield pair }
    self
  end

  def dig(name, *names)
    raise TypeError, "#{name} is not a symbol nor a string" unless name.respond_to?(:to_sym)
    @table.dig(name.to_sym, *names)
  end

  def delete_field(name)
    name = name.to_sym
    unless @table.key?(name)
      return yield if block_given?
      raise NameError, "no field '#{name}' in #{inspect}"
    end
    @table.delete(name)
  end

  def inspect
    "#<#{self.class}#{@table.map { |k, v| " #{k}=#{v.inspect}" }.join(",")}>"
  end
  alias to_s inspect

  def ==(other) = other.is_a?(OpenStruct) && to_h == other.to_h
  def eql?(other) = other.is_a?(OpenStruct) && to_h.eql?(other.to_h)
  def hash = @table.hash
end
