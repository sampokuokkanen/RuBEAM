class Conf
  class << self
    def option(key, default = nil, &normalize)
      key = key.to_sym
      return if keys.include?(key)
      attr_reader key
      define_method("#{key}=") do |v|
        v = normalize.call(v) if normalize
        instance_variable_set(:"@#{key}", v)
      end
      keys << key
      defaults[key] = default
    end
    def register(list)
      Array(list).each { |k| option(k, nil) }
    end
    def options = keys.dup
    def defaults = @defaults ||= {}
    private
    def keys = @keys ||= []
  end
  option :a, 1
  option(:b, 2) { |x| x.to_s }
  def initialize
    self.class.defaults.each { |k, v| instance_variable_set(:"@#{k}", v) }
  end
end
Conf.register([:c, :d])
c = Conf.new
c.b = 5
c.c = 7
p c.a, c.b, c.c, c.d, Conf.options
