class MyErr < StandardError
  def initialize(msg = nil, code: 0) = (super(msg); @code = code)
  attr_reader :code
end
def t
  yield
rescue => e
  p [e.class, e.message, e.cause&.message]
end
orig = ArgumentError.new("orig")
t { raise MyErr.new("a"), cause: orig }
t { raise MyErr, "b", cause: orig }
t { raise MyErr, cause: orig }
t { raise "str", cause: orig }
t { raise MyErr.new("a"), "other" }
t { raise MyErr, "c", ["x:1"] }
t { raise MyErr.new("m", code: 3) }
t { begin; raise "in"; rescue; raise MyErr, "out"; end }
t { begin; raise "in"; rescue; raise MyErr, "out", cause: nil; end }
def tr(e)
  begin
    raise MyErr.new("t"), cause: e
  rescue => error
    error
  end
end
p tr(orig).cause.message
