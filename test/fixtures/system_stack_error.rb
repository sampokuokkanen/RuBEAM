p 1.real?, 1.5.real?, (2**70).real?, (0.0 / 0).real?, (1.0 / 0).real?
p SystemStackError.ancestors.take(2), SystemStackError.new("x").message, NoMemoryError.superclass
begin
  raise SystemStackError, "deep"
rescue SystemStackError => e
  p e
end
begin
  raise SystemStackError, "deep"
rescue StandardError
  p :no
rescue Exception => e
  p e.class
end
