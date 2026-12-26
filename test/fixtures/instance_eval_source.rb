# instance_eval of source text: a file in a class's own little language (importmap.rb)
class Pins
  Pin = Struct.new(:name, :to)
  attr_reader :pins, :title

  def initialize = @pins = {}

  def draw(source, path)
    instance_eval(source, path)
    self
  end

  def pin(name, to: "#{name}.js") = @pins[name] = Pin.new(name, to)
  def groups(names, &block) = names.each(&block)

  private

  def secret = "private methods too"
end

pins = Pins.new.draw(<<~'PINS', "pins.rb")
  # a comment
  pin "app"
  pin "chart", to: "chart.min.js" # and another
  @title = "Pins of #{self.class}"
  %w[a b].each { |n| pin "lib/#{n}" }
  extra = secret.upcase
  pin extra if pins.size == 4 # last
PINS
puts pins.title
pins.pins.each_value { |x| puts "#{x.name} => #{x.to}" }

other = Pins.new
p other.instance_eval("pin 'one'; @pins.size"), other.pins.keys
p other.instance_eval("@pins.size + 1"), Pins.new.instance_eval("@pins.size")

begin
  Pins.new.draw("pin 'a'\n\npin nope", "/srv/pins.rb")
rescue NameError => e
  puts e.message[/nope/]
end
p other.respond_to?(:pin), Pins.new.public_methods(false).none? { |m| m.to_s.include?("eval") }
