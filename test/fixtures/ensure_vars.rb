# `ensure` sees what the body and the rescue assigned before it
def outcome
  yield
rescue Exception => error
  puts "rolled back"
  raise
ensure
  puts "committed" unless error
end

outcome { puts "work" }
begin
  outcome { raise "bad" }
rescue => e
  puts e.message
end

def steps(fail)
  stage = "start"
  begin
    stage = "opened"
    raise ArgumentError, "x" if fail
    stage = "done"
  rescue ArgumentError
    stage = "rescued"
    raise
  ensure
    puts stage
  end
end
steps(false)
begin
  steps(true)
rescue ArgumentError => e
  puts "again #{e.message}"
end

def unrescued
  n = 0
  begin
    n = 1
    raise "y"
  ensure
    puts n
  end
end
begin
  unrescued
rescue => e
  puts e.message
end

class Log
  attr_reader :state
  def run
    @state = "open"
    begin
      @state = "used"
      return 5
    ensure
      @state += " closed"
      puts @state
    end
  end
end
l = Log.new
p l.run, l.state

# changes made by calls, not just assignments
def calls(fail)
  list = []
  begin
    list << 1
    list.push(2)
    raise "z" if fail
    list << 3
  rescue
    list << :rescued
  ensure
    list << :end
  end
  list
end
p calls(false), calls(true)

# leaving a loop from inside
def loops
  seen = []
  i = 0
  while i < 5
    begin
      i += 1
      next if i == 2
      break if i == 4
      seen << i
    ensure
      seen << :e
    end
  end
  seen
end
p loops

def nested
  log = []
  begin
    begin
      log << "a"
      raise "inner"
    ensure
      log << "b"
    end
  rescue => e
    log << e.message
  ensure
    log << "c"
  end
  log
end
p nested

def wins
  return 1
ensure
  return 2
end
p wins

def swallowed
  raise "lost"
ensure
  return :kept
end
p swallowed

def in_block
  out = []
  [1, 2].each do |x|
    begin
      out << x
    ensure
      out << -x
    end
  end
  out
end
p in_block

class Counter
  attr_reader :n, :log
  def initialize
    @n = 0
    @log = []
    begin
      bump
      @log << "init"
    ensure
      @log << "made"
    end
  end
  def bump = @n += 1
  def risky
    bump
    @log << "in"
    raise "no"
  rescue
    bump
    @log << "saw #{@n}"
  ensure
    bump
    @log << "end #{@n}"
  end
end
c = Counter.new
c.risky
p c.n, c.log

def value
  x = 1
  begin
    x + 1
  ensure
    x = 100
  end
end
p value
