# Ruby's keeps each key it has formatted in a Hash behind a Mutex. One formatter,
# set on the class, serves every request here, and each has a copy of it: the key is
# formatted each time.
class Jbuilder::KeyFormatter
  def format(key)
    value = key.is_a?(Symbol) ? key.name : key.to_s
    @formats.each { |func| value = func.is_a?(Proc) ? func.call(value) : value.send(func) }
    @formats_with_options.each { |func, params| value = func.is_a?(Proc) ? func.call(value, *params) : value.send(func, *params) }
    value
  end
end
