ts = 3.times.map { |i| Thread.new(i) { |n| n * 10 } }
p ts.map(&:value), ts.map(&:value)
t = Thread.new { raise ArgumentError, "boom" }
t.report_on_exception = false
begin
  t.join
rescue => e
  puts "#{e.class}: #{e.message}"
end
p t.alive?, t.status
t = Thread.new { sleep 5 }
p t.join(0.05), t.alive?
t.kill
p t.join.equal?(nil), t.value, t.alive?
a = Thread.new { Thread.current[:k] = 1; Thread.current[:k] }
p a.value, Thread.current[:k]
p a.join == a, Thread.current == Thread.current
outer = [1, 2]
p Thread.new { outer.sum }.value
begin
  Thread.new
rescue ThreadError => e
  p e.message
end
