FLAG = false
ON = true

class Box
  if FLAG
    SIZE = 1
    def kind = :flagged
  else
    def kind = :plain
  end

  if ON
    WIDTH = 2
    def width = WIDTH
  else
    def width = 0
  end
end

p Box.new.kind, Box.const_defined?(:SIZE), Box.new.width, Box::WIDTH
begin
  Box::SIZE
rescue NameError => e
  puts e.message
end
