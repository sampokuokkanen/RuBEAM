# A core class's method as an object, called on a subclass's object that has its own
%i[default size [] key? fetch store default_proc].each { |n| p Hash.instance_method(n).class }
p Hash.instance_method(:default).bind_call(Hash.new(5)), Hash.instance_method(:default_proc).bind_call({})
p Hash.instance_method(:[]).bind_call({a: 1}, :a), Hash.instance_method(:size).bind({a: 1}).call
p Array.instance_method(:first).bind_call([3, 4]), String.instance_method(:upcase).bind_call("a")
class Defaults < Hash
  def default(*) = 9
  def size = 100
end
h = Defaults.new
h[:a] = 1
p Hash.instance_method(:size).bind_call(h), h.size, Hash.instance_method(:default).bind_call(h)
begin
  Hash.instance_method(:size).bind_call([])
rescue TypeError => e
  puts e.message
end
begin
  Hash.instance_method(:nope)
rescue NameError => e
  puts e.message
end
p [].method(:push).source_location, "".method(:upcase).source_location
