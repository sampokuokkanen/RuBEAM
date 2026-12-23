# ENV is the process's environment, also in a program with a []= and a delete
# of its own (whose calls of those names may change their receiver)
class Bag
  def []=(k, v)
    @h ||= {}
    @h[k] = v
  end
  def [](k) = @h[k]
  def delete(k) = (@h ||= {}).delete(k)
  def update(h) = @h = h
  def replace(h) = @h = h
  def clear = @h = {}
  def store(k, v) = self[k] = v
  def merge!(h) = @h = @h.merge(h)
end

ENV["ENVTEST_A"] = "a"
p ENV["ENVTEST_A"], ENV.fetch("ENVTEST_A"), ENV.key?("ENVTEST_A")
ENV["ENVTEST_A"] ||= "not this"
ENV["ENVTEST_B"] ||= "b"
p ENV["ENVTEST_A"], ENV["ENVTEST_B"]
p ENV.delete("ENVTEST_B"), ENV["ENVTEST_B"], ENV.delete("ENVTEST_B")
ENV["ENVTEST_A"] = nil
p ENV.key?("ENVTEST_A"), ENV["ENVTEST_A"]
ENV.store("ENVTEST_C", "c")
ENV.update("ENVTEST_D" => "d", "ENVTEST_E" => "e")
ENV.merge!("ENVTEST_F" => "é")
p ENV.values_at("ENVTEST_C", "ENVTEST_D", "ENVTEST_E", "ENVTEST_F")
p ENV.fetch("ENVTEST_NO", "default"), ENV.fetch("ENVTEST_NO") { |k| k.downcase }
begin
  ENV.fetch("ENVTEST_NO")
rescue KeyError => e
  puts e.message
end
begin
  ENV["ENVTEST_A"] = 1
rescue TypeError => e
  puts e.message
end

module Settings
  def self.set(k, v)
    ENV["ENVTEST_#{k}"] = v
    self
  end
  def self.quiet
    old, ENV["ENVTEST_C"] = ENV["ENVTEST_C"], "quiet"
    yield
  ensure
    ENV["ENVTEST_C"] = old
  end
end
Settings.set("G", "g")
Settings.quiet { p ENV["ENVTEST_C"] }
p ENV["ENVTEST_G"], ENV["ENVTEST_C"]
%w[H I].each { |k| ENV["ENVTEST_#{k}"] = k }
p ENV.to_h.select { |k, _| k.start_with?("ENVTEST_") }.sort
Thread.new { ENV["ENVTEST_H"] = "from a thread" }.join
puts ENV["ENVTEST_H"], `echo $ENVTEST_H`
b = Bag.new
b["x"] = 1
p b["x"]
