# ActiveSupport::ExecutionWrapper: its hooks, callbacks of other kinds between them, and what they throw and raise
require "active_support"
require "active_support/execution_wrapper"

class Hook
  def initialize(name, fail: nil) = (@name = name; @fail = fail)
  def run
    puts "run #{@name}"
    throw :abort if @fail == :abort
    raise "no #{@name}" if @fail == :raise
    "state of #{@name}"
  end
  def complete(state) = puts("complete #{@name} #{state.inspect}")
end
class Nothing
  def run = (puts "nothing"; nil)
  def complete(state) = puts("completed #{state.inspect}")
end
def try(wrapper)
  yield
rescue => e
  puts "#{e.class}: #{e.message}"
ensure
  p wrapper.active?
end

class Plain < ActiveSupport::ExecutionWrapper; end
p Plain.wrap { Plain.active? }, Plain.active?

class Hooked < ActiveSupport::ExecutionWrapper
  register_hook Hook.new("a")
  to_run { puts "to_run #{self.class}"; @seen = 1 }
  register_hook Hook.new("outer"), outer: true
  register_hook Nothing.new
  to_run :named
  to_complete { puts "to_complete #{@seen.inspect}" }
  to_complete(:after) { puts "after" }
  def named = puts("named #{@seen.inspect}")
end
try(Hooked) { p Hooked.wrap { puts "work"; Hooked.wrap { puts "inside" }; 5 } }
try(Hooked) { Hooked.wrap { raise "work failed" } }
state = Hooked.run!
p Hooked.active?, Hooked.run!.equal?(ActiveSupport::ExecutionWrapper::Null)
state.complete!
p Hooked.active?
class Reset < ActiveSupport::ExecutionWrapper
  register_hook Hook.new("reset")
end
Reset.run!(reset: true)
Reset.run!(reset: true).complete!
Hooked.perform { puts "performed" }

class Aborting < ActiveSupport::ExecutionWrapper
  register_hook Hook.new("first")
  register_hook Hook.new("aborts", fail: :abort)
  register_hook Hook.new("last")
end
try(Aborting) { Aborting.wrap { puts "aborted work" } }

class Raising < ActiveSupport::ExecutionWrapper
  register_hook Hook.new("first")
  register_hook Hook.new("raises", fail: :raise)
end
try(Raising) { Raising.wrap { puts "never" } }

class Conditional < ActiveSupport::ExecutionWrapper
  to_run(if: -> { true }) { puts "if true" }
  to_run(unless: -> { true }) { puts "unless true" }
  register_hook Hook.new("c")
end
try(Conditional) { Conditional.wrap { puts "conditional" } }

class Around < ActiveSupport::ExecutionWrapper
  register_hook Hook.new("x")
  set_callback(:run, :around) { |_, block| puts "before"; block.call; puts "after" }
end
try(Around) { Around.wrap { puts "around" } }

class Below < Hooked
  register_hook Hook.new("below")
end
try(Below) { Below.wrap { puts "below work" } }
Thread.new { Hooked.wrap { puts "in a thread" } }.join

# what a hook before the one that throws has set stays
class Stopped < ActiveSupport::ExecutionWrapper
  to_run { @first = 1 }
  to_run :stop
  to_run { @third = 3 }
  to_complete { p [@first, @third] }
  to_complete(:after) { p [:after, @first] }
  def stop = throw(:abort)
  def halted_callback_hook(filter, name) = puts("halted #{name} by #{filter.inspect}")
end
try(Stopped) { Stopped.wrap { puts "stopped, and runs" } }
class Answers < ActiveSupport::ExecutionWrapper
  to_run { 5 }
  to_complete { 6 }
end
p Answers.new.run, Answers.new.complete, Answers.new.run_callbacks(:run), Answers.new.run_callbacks(:run) { 7 }, Stopped.new.run, Plain.new.run
p Answers.new.run_callbacks("run"), Answers.new.run_callbacks("complete")
