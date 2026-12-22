# Calls with literal keywords go straight to a method's keyword entry
# (Compiler.kw_def); attr_accessor writers are written at the call site.
class Box
  attr_accessor :w, :h
  attr_reader :log

  def initialize = (@w = 0; @h = 0; @log = [])

  def area(scale:, offset: scale * 2) = w * h * scale + offset
  def resize!(by:, also: nil) = (@w += by; @h += (also || by); self)
  def self.build(w:, h: 1) = new.tap { |b| b.w = w; b.h = h }
  def pair(a, b:, c: a + b) = [a, b, c]
end

class Wide < Box
  def w=(v)
    @log << "Wide#w=(#{v})"
    @w = v * 10
  end
end

class Plain
  attr_writer :w
  def w = @w
end

class Recorder
  attr_reader :seen
  def initialize = (@seen = [])
  def add(x) = (@seen << x; x)
end
rec = Recorder.new

b = Box.new
b.w = 3
b.h = 4
p [b.w, b.h]
p b.area(scale: 2)
p b.area(offset: 1, scale: 2)
p b.area(scale: rec.add(1), offset: rec.add(2)), b.area(offset: rec.add(3), scale: rec.add(4)), rec.seen
b.resize!(by: 2)
p [b.w, b.h]
b.resize!(also: 5, by: 1)
p [b.w, b.h]
p Box.build(w: 7).then { |x| [x.w, x.h] }
p Box.build(h: 2, w: 3).then { |x| [x.w, x.h] }
p b.pair(1, b: 2), b.pair(1, c: 9, b: 2)

w = Wide.new
w.w = 2
p [w.w, w.log]
boxes = [Box.new, Wide.new, Plain.new]
boxes = boxes.map { |x| x.w = 5; x }
p boxes.map(&:w)

begin
  b.area
rescue ArgumentError => e
  p e.message
end
begin
  b.area(scale: 1, nope: 2)
rescue ArgumentError => e
  p e.message
end
opts = { scale: 3 }
p b.area(**opts)
