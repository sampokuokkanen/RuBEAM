# What a library's code does with the program's own classes, which it can't name. A quick
# compile leaves them out of the lists in the library's code (Compiler.own_classes), so
# the same answers have to come from the calls it makes for any other class.
require_relative "library_calls/shelf"

class Book < Shelf::Item
  def self.kind = "book"
  def extra = ", #{pages} pages"
  def pages = 100
  def weight = 2
  def secret = "a book tells"
  def name=(n)
    @name = n.upcase
  end
  protected def rank = 5
  private def shorten(text) = text[0, 1]
end

class Lamp
  attr_accessor :name
  def self.kind = "lamp"
  def self.build(name) = new.tap { |l| l.name = name }
  def label = "a lamp"
  def weight = 3.5
  def notes = @notes ||= []
  def note(text) = notes << text
  def +(other) = "#{name} and #{other.name}"
  def [](i) = name[i]
  def each_item = (yield 1; yield name)
  def method_missing(name, *args) = name == :secret ? "guessed" : super
  def respond_to_missing?(name, all = false) = false
  private

  def hidden = 1
end

class Trunk < Shelf::Box
  def weight = 10
  private def secret = "locked"
end

def try
  yield
rescue NoMethodError => e
  "#{e.class}: #{e.message[/\A[^\n]*?(private|undefined|protected) method '\w+'/]}"
end

book, lamp, trunk, item = Book.new("ruby"), Lamp.build("lava"), Trunk.new("oak"), Shelf::Item.new("pen")
[book, lamp, trunk, item].each { |x| p Shelf.describe(x), Shelf.which(x) }
[book, lamp, trunk, item].each { |x| p try { Shelf.peek(x) }, try { Shelf.told(x) } }
p book.reveal, trunk.reveal, item.reveal
p Shelf.total([book, lamp, trunk]), try { Shelf.total([item]) }
p [book, lamp, trunk, item].map { |x| Shelf.rename(x) }
p [Book, Lamp, Trunk, Shelf::Box].map { |c| Shelf.build(c) }
p Shelf.sort([Book.new("c"), Trunk.new("a"), Shelf::Item.new("b")]), Shelf.max(Book.new("a"), Trunk.new("b"))
p try { book.above?(item) }, try { item.above?(book) }, Book.new("x") == Trunk.new("x"), Book.new("x") == Lamp.build("x")
p Shelf.plus(Lamp.build("a"), Lamp.build("b")), Shelf.plus(1, 2), try { Shelf.plus(book, lamp) }
p Shelf.at(Lamp.build("abc"), 1), Shelf.at([1, 2], 1), Shelf.each(Lamp.build("abc"))
b = Book.new("long name")
p b.rename, b.name, b.note("x").notes
