# A class_eval of several methods defines them together: the last of a name, over
# those that were there, with the visibility the text gives them
class Card
  def suit = "compiled"
end

Card.class_eval("def a = 1\ndef b = a + 1\ndef a = 10\n", __FILE__, __LINE__)
c = Card.new
p c.a, c.b, c.suit
Card.class_eval("def b = 5\nprivate\ndef c = 6\npublic\ndef d = c\n", __FILE__, __LINE__)
p c.b, c.d, c.respond_to?(:c), Card.method_defined?(:d)
Card.class_eval("def self.make = new\ndef e = 7\ndef self.two = [make.e, 2]\n", __FILE__, __LINE__)
p Card.two
Card.define_method(:f, Card.instance_method(:e))
p c.f, Card.instance_methods(false).sort - [:suit]
