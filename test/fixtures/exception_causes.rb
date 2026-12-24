# What's raised while an exception is handled has it as its cause, however
# deep, and whoever raises it
def why(e) = e.cause.nil? ? e.message : "#{e.message} <- #{why(e.cause)}"
def deep = raise(ArgumentError, "deep")
def handles
  raise "first"
rescue
  deep
end

def show
  yield
rescue Exception => e
  puts why(e)
end

show { handles }
show { begin; raise "a"; rescue; raise "b"; end }
show { begin; raise "a"; rescue; [1].each { |x| raise "in a block" }; end }
show { begin; raise "a"; rescue; 1 / 0; end }
show { begin; raise "a"; rescue; Integer("x"); end }
show { begin; raise "a"; rescue; nil.foo; end }
show { begin; raise "a"; rescue; raise TypeError, "none", cause: nil; end }
show { begin; raise "a"; rescue; raise TypeError, "given", cause: StandardError.new("other"); end }
show { begin; raise "a"; rescue; raise; end }
show { begin; raise "a"; rescue => e; raise e; end }

# handled: a cause no more
show { begin; raise "a"; rescue; end; deep }
show { begin; raise "a"; rescue; begin; raise "inner"; rescue; end; deep; end }
def leaves
  raise "a"
rescue
  return [1].map { |x| x }.first
end
show { leaves; deep }
show { [1].each { begin; raise "a"; rescue; [2].first; break; end }; deep }
show { catch(:out) { begin; raise "a"; rescue; throw :out; end }; deep }
n = 0
show do
  begin
    n += 1
    raise "try #{n}"
  rescue
    retry if n < 3
    deep
  end
end

# three of them, and one raised again that is a cause itself: no circle
show { begin; begin; raise "a"; rescue; raise "b"; end; rescue; deep; end }
show { begin; begin; raise "a"; rescue; raise "b"; end; rescue => e; raise e.cause; end }

# what a clause assigns, and answers, as before
def both
  x = 1
  y = begin
    raise "a"
  rescue => e
    x = [2].first
    e.message + "!"
  end
  [x, y]
end
p both
