# a bare `raise` in a rescue re-raises the exception being handled
def a
  yield
rescue Exception
  puts "cleanup"
  raise
end

def b
  begin
    raise ArgumentError, "boom"
  rescue Exception
    [1].each { |i| puts i }
    raise
  end
end

def c
  begin
    raise "c"
  rescue => e
    begin
      raise "inner"
    rescue
      puts "in"
    end
    raise
  end
end

def d
  raise "first"
rescue => e
  raise TypeError, "second"
end

def show
  yield
rescue Exception => e
  p [e.class, e.message, e.cause&.message]
end

show { a { raise "A" } }
show { b }
show { c }
show { d }
