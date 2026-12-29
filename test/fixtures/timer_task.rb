# Concurrent::TimerTask: a block run every so often on a thread of its own
require "concurrent"

ran = Queue.new
task = Concurrent::TimerTask.new(execution_interval: 0.05) { ran << :run }
p task.running?, task.execution_interval
task.execute
p 3.times.map { ran.pop }, task.running?
task.shutdown
sleep 0.15
ran.clear
sleep 0.15
p ran.size, task.running?

# at once with run_now, and what observers are told
told = Queue.new
n = Queue.new
task = Concurrent::TimerTask.new(execution_interval: 0.05, run_now: true) do
  n << 1
  raise ArgumentError, "second" if n.size == 2
  n.size
end
task.add_observer { |time, value, error| told << [time.class, value, error.class, error&.message] }
task.execute
p 3.times.map { told.pop }
task.shutdown

# one that waits long stops at once
task = Concurrent::TimerTask.new(execution_interval: 60) { ran << :never }
task.execute
task.shutdown
sleep 0.1
p task.running?, ran.size

begin
  Concurrent::TimerTask.new(execution_interval: 0) { }
rescue ArgumentError => e
  p e.class
end
begin
  Concurrent::TimerTask.new
rescue ArgumentError => e
  p e.message
end

# an observer that raises doesn't stop it
class Raises
  def update(*) = raise("told")
end
p Concurrent::TimerTask.new(execution: 0.02) { }.execution_interval
runs = Queue.new
task = Concurrent::TimerTask.new(execution_interval: 0.02, run_now: true) { runs << 1 }
task.add_observer(Raises.new)
task.execute
p 3.times.map { runs.pop(timeout: 5) }, task.running?
task.shutdown
p task.running?, task.wait_for_termination(5)

# the block is given its task
seen = Queue.new
task = Concurrent::TimerTask.new(execution_interval: 0.02) { |me| seen << me.running?; me.shutdown }
task.execute
p seen.pop(timeout: 5)
sleep 0.1
p task.running?, seen.size

# started again while it ends
gate, inside = Queue.new, Queue.new
task = Concurrent::TimerTask.new(execution_interval: 0.02) { inside << 1; gate.pop(timeout: 5) }
task.execute
inside.pop
task.shutdown
p task.running?
task.execute
20.times { gate << 1 }
p task.running?, 3.times.map { inside.pop(timeout: 5) }
task.shutdown
