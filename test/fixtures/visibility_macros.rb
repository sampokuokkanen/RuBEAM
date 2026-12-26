# private, protected and public given in a class method, to methods it defines
class Base
  def self.holds(name, klass)
    define_method(name) { @held }
    protected(name)
    const_set(:KLASS, klass)
  end

  def self.secret(*names)
    names.each { |name| define_method(name) { name } }
    private(*names)
  end

  def self.open(name) = public(name)

  def initialize(held) = @held = held
end

class Letter < Base
  holds :text, String
  p secret(:a, :b)
  secret :c
  open :c

  def shout = text.upcase
  def same?(other) = other.text == text
  def seen = [a, b, c]
end

letter = Letter.new("hi")
p letter.shout, letter.same?(Letter.new("hi")), letter.seen, Letter::KLASS
p %i[text a c].map { |name| letter.respond_to?(name) }, letter.send(:a), letter.public_send(:c)

%i[text a].each do |name|
  letter.public_send(name)
rescue NoMethodError => e
  puts e.message
end

begin
  Letter.open(:missing)
rescue NameError => e
  puts e.message
end
