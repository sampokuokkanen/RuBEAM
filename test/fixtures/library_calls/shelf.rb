# A library: it knows none of the classes it's given (test/fixtures/library_calls.rb)
module Shelf
  class Item
    attr_accessor :name
    attr_reader :notes

    def initialize(name) = (@name, @notes = name, [])
    def self.kind = "item"
    def self.build(*args) = new(*args)
    def label = "#{kind} #{name}#{extra}"
    def kind = self.class.kind
    def extra = nil
    def note(text) = (@notes << text; self)
    def rename = (self.name = shorten(name); name)
    def ==(other) = other.is_a?(Item) && name == other.name
    def <=>(other) = name <=> other.name
    include Comparable

    def reveal = secret
    protected def rank = 1
    def above?(other) = rank > other.rank

    private

    def secret = "item's secret"
    def shorten(text) = text[0, 3]
  end

  class Box < Item
    def self.kind = "box"
  end

  # of an object it can't know the class of
  def self.describe(x) = [x.name, x.label, x.class.kind, x.respond_to?(:secret), x.is_a?(Item), Item === x]
  def self.peek(x) = x.secret
  def self.told(x) = x.send(:secret)
  def self.total(xs) = xs.sum { |x| x.weight }
  def self.rename(x) = (x.name = "new"; x.note("renamed"); [x.name, x.notes])
  def self.build(c) = c.build("built").label
  def self.sort(xs) = xs.sort.map(&:name)
  def self.max(a, b) = a > b ? a.name : b.name
  def self.plus(a, b) = a + b
  def self.at(x, i) = x[i]
  def self.each(x) = [].tap { |out| x.each_item { |i| out << i } }
  def self.which(x)
    case x
    when Box then "a box"
    when Item then "an item"
    else "something else"
    end
  end
end
