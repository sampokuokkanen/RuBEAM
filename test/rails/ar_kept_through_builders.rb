# Chains written like an association's (ar_kept_through.rb), on what isn't Active Record's: they run as written
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name }
  create_table(:items) { |t| t.integer :shop_id; t.string :name }
end
class Shop < ActiveRecord::Base
  has_many :items
  has_many :coded, class_name: "Item"
  has_many :lines, class_name: "Item"
end
class Item < ActiveRecord::Base
end

# a query builder of the program's own, that changes itself
class Report
  attr_reader :wheres
  def initialize = @wheres = []
  def where(**c)
    @wheres << c
    self
  end
  def order(by)
    @by = by
    self
  end
  def count = @wheres.size
  def to_a = [@wheres, @by]
end
class Page
  attr_reader :items
  def initialize = @items = Report.new
  def narrow(shop)
    items.where(shop: shop).count
    items.where(live: true).order(:id).to_a
  end
end

# what takes every call
class Recorder < BasicObject
  def initialize(calls) = @calls = calls
  def method_missing(name, *args, **kw, &block) = name == :to_a ? @calls : ::Recorder.new(@calls + [[name, args, kw]])
  def respond_to_missing?(*) = true
end
class Cart
  def coded = Recorder.new([])
end

# builders whose calls aren't written `def where`
class Aliased < Report
  def filter(**c)
    @wheres << c
    self
  end
  alias where filter
end
class Defined
  attr_reader :asked
  def initialize = @asked = []
  define_method(:where) do |**c|
    @asked << c
    self
  end
  def count = @asked.size
end
class Listed
  attr_reader :parts
  def initialize = @parts = { where: [], order: [] }
  def method_missing(name, *args, **opts)
    return super unless @parts.key?(name)
    @parts[name] << [*args, opts]
    self
  end
  def respond_to_missing?(name, all = false) = @parts.key?(name) || super
  def count = @parts[:where].size
end
class Pages
  attr_reader :items, :lines
  attr_accessor :coded
  def initialize = (@items, @rows, @coded = Aliased.new, Defined.new, Listed.new)
end

# not an association
class Bare
  def items = nil
end

class Shelf
  def items = self
  def where(*args) = (@asked = args; self)
  def order(*by) = [:ordered, *by, @asked].compact
  def notes = [3, 1, 2]
end

Shop.create!(name: "a").items.create!(name: "a0")
p Shop.first.items.order(:id).first.name, Shop.first.items.where(name: "a0").count

puts "== a query builder"
page = Page.new
p page.narrow(3), page.items.wheres
page.items.where(z: 1).count
p page.items.wheres, Cart.new.coded.where(a: 1).order(:b).to_a

pages = Pages.new
2.times do |i|
  pages.items.where(shop: i).count
  pages.rows.where(shop: i).count
  pages.coded.where(shop: i).count
end
p pages.items.wheres, pages.rows.asked, pages.coded.parts

puts "== not an association"
p Shelf.new.items.order(:id).first, Shelf.new.items.where(x: 1).order(:id).to_a
begin
  nil.items.order(:id).to_a
rescue NoMethodError => e
  puts e.message
end
begin
  Bare.new.items.order(:id).to_a
rescue NoMethodError => e
  puts e.message
end
p Shelf.new.items.order(:id).map { |x| x }, Shelf.new.items.where(a: 1).order(:b).each { |x| x }
