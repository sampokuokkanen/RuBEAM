# `extend self`, and a singleton method over the module's own: super finds it
module Writer
  def write(text, mark: "") = "wrote #{text}#{mark}"
  def twice(x) = x * 2
  extend self
end
module Writer
  def self.write(text, mark: "!")
    return super if text.empty?
    "own #{text}, #{super(text, mark: "?")}"
  end
  def self.twice(x) = super + 1
end
p Writer.write("a"), Writer.write(""), Writer.twice(4)
class Uses
  include Writer
end
p Uses.new.write("b"), Uses.new.twice(1)
