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

# joined again after a join that didn't wait long enough
slow = Thread.new { sleep 0.1; :done }
p slow.join(0.01), slow.join(0.01), slow.join(5)&.value, slow.value
late = Thread.new { sleep 0.05; raise ArgumentError, "too late" }
late.report_on_exception = false
p late.join(0.01)
sleep 0.1
begin
  late.join(5)
rescue ArgumentError => error
  p error.message
end
