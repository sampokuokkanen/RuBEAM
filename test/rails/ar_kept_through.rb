# Chains on an association, written out in the program: RuBEAM keeps their statements (RuBEAM.KeptQueries). Each runs
# several times, with other owners and values, and those that must run as written are among them.
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name; t.string :code }
  create_table(:items) { |t| t.integer :shop_id; t.string :name; t.integer :price; t.boolean :listed, default: true; t.string :type; t.integer :state, default: 0; t.string :shop_code; t.string :kind }
  create_table(:notes) { |t| t.integer :subject_id; t.string :subject_type; t.string :text }
  create_table(:parts) { |t| t.integer :item_id; t.integer :size }
end

class Floor
  class << self
    attr_accessor :price, :found, :asked
  end
end

class Shop < ActiveRecord::Base
  has_many :items
  has_many :gadgets
  has_many :inversed, class_name: "Item", inverse_of: :shop
  has_many :coded, class_name: "Item", primary_key: :code, foreign_key: :shop_code
  has_many :cheap, -> { where("price < 3") }, class_name: "Item"
  has_many :dear, class_name: "Dear", foreign_key: :shop_id
  has_many :other_items, class_name: "Admin::Item", foreign_key: :shop_id
  has_many :notes, as: :subject
  has_many :parts, through: :items
  has_many :own, class_name: "Item" do
    def order(*) = super(price: :desc)
  end
  has_many :odd, class_name: "Odd", foreign_key: :shop_id

  def listed_names = items.listed.order(:name).pluck(:name)
end

class Item < ActiveRecord::Base
  belongs_to :shop, optional: true
  has_many :parts
  has_many :notes, as: :subject
  enum :state, { fresh: 0, sold: 1 }
  enum :kind, { big: "b", small: "s" }, prefix: true
  normalizes :shop_code, with: ->(c) { c.presence }
  alias_attribute :title, :name
  scope :listed, -> { where(listed: true) }
  scope :by_price, -> { order(price: :desc) }
  scope :over, -> { where("price > ?", Floor.price) }
  scope :two, -> { limit(2) }
  scope :floor, -> { where("price >= ?", Floor.price) }
  scope :kinds, -> { where(listed: true) }
end

class Gadget < Item
  scope :listed, -> { where(listed: false) }
end

class Dear < ActiveRecord::Base
  self.table_name = "items"
  self.inheritance_column = nil
  default_scope { where("price > 2") }
  scope :listed, -> { where(listed: true) }
end

class Odd < ActiveRecord::Base
  self.table_name = "items"
  self.inheritance_column = nil
  def self.where(*args) = args.empty? ? super : super.rewhere(price: Floor.price)
end

module Admin
  class Item < ActiveRecord::Base
    self.table_name = "items"
    self.inheritance_column = nil
    scope :floor, -> { where(listed: true) }
    scope :kinds, -> { where("price >= ?", Floor.price) }
  end
end

class Note < ActiveRecord::Base
  belongs_to :subject, polymorphic: true
end

class Part < ActiveRecord::Base
  belongs_to :item
end

a = Shop.create!(name: "a", code: "A")
b = Shop.create!(name: "b", code: "B")
[a, b].each_with_index do |shop, j|
  6.times do |i|
    item = shop.items.create!(name: "#{shop.name}#{i}", price: i + j, listed: i != 2, state: i % 2, kind: i.even? ? "big" : "small", shop_code: j == 0 ? "B" : "A")
    item.parts.create!(size: i)
    item.notes.create!(text: "on #{item.name}") if i < 2
  end
  shop.gadgets.create!(name: "#{shop.name}g", price: 9, listed: false)
  shop.notes.create!(text: "shop #{shop.name}")
end

names = ->(records) { records.map(&:name).join(" ") }
ActiveSupport::Notifications.subscribe("sql.active_record") { |*, p| Floor.asked += [[p[:name], p[:sql], p[:type_casted_binds]]] if Floor.asked }

2.times do |round|
  Floor.price = round * 3
  [a, b, Shop.find(a.id), Shop.find(b.id)].each do |shop|
    puts "== round #{round}, #{shop.name}"
    puts names.(shop.items.listed.order(:id).limit(3).to_a)
    puts names.(shop.items.where(listed: false).order(:id).to_a)
    puts names.(shop.items.where(listed: round == 0, price: 1 + round).to_a)
    puts names.(shop.items.by_price.to_a)
    puts shop.items.order(:id).first.name, shop.items.order(:id).last.name, shop.items.listed.first.name, shop.items.by_price.last.name
    puts shop.items.where(price: 2).count, shop.items.listed.count, shop.items.where(name: "a1").exists?, shop.items.where(name: :b1).exists?
    p shop.items.listed.order(:name).pluck(:name, :price), shop.items.order(price: :desc).pluck(:title), shop.listed_names
    puts names.(shop.items.where.not(price: 2).order(:id).to_a), shop.items.where.not(name: "a1", listed: true).count
    puts names.(shop.items.listed.where.not(id: shop.items.order(:id).first.id).limit(2).to_a)
    puts names.(shop.items.over.order(:id).to_a), names.(shop.items.two.to_a), names.(shop.items.floor.order(:id).to_a), names.(shop.items.kinds.order(:id).to_a)
    puts names.(shop.other_items.floor.order(:id).to_a), names.(shop.other_items.kinds.order(:id).to_a)
    puts names.(shop.gadgets.order(:id).to_a), names.(shop.gadgets.listed.to_a), shop.gadgets.where(price: 9).first.class
    puts names.(shop.inversed.order(:id).to_a), shop.inversed.order(:id).first.shop.equal?(shop)
    puts names.(shop.coded.order(:id).limit(2).to_a), names.(shop.cheap.order(:id).to_a), names.(shop.dear.listed.order(:id).to_a)
    puts names.(shop.own.order(:id).to_a), names.(shop.odd.where(price: 1).order(:id).to_a)
    p shop.notes.order(:id).pluck(:text), shop.notes.where(text: "on a1").count, shop.parts.where(size: 2).count, shop.parts.order(:id).first.size
    # values that write other SQL, or that no row can have
    puts shop.items.where(name: nil).count, shop.items.where(price: [1, 2]).count, shop.items.where(price: 1..3).count
    puts shop.items.where.not(name: nil).count, shop.items.where.not(price: [1, 2]).count
    none, list, far, text = nil, [1, 2], 10**30, "1"
    puts shop.items.where(price: none).count, shop.items.where(price: list).count, shop.items.where(price: far).count, shop.items.where(price: text).count
    puts shop.items.where.not(price: none).count, shop.items.where.not(price: list).count, shop.items.where.not(price: far).count, shop.items.where.not(price: text).count
    # enums, by name and by number
    puts shop.items.where(state: :sold).count, shop.items.where(state: "fresh").count, shop.items.where(state: 1).count, shop.items.where.not(state: :sold).count
    puts shop.items.where(kind: "bogus").count, shop.items.where.not(kind: "bogus").count, shop.items.where.not(kind: :bogus).count, shop.items.where.not(state: :bogus).count
    puts shop.items.where(shop_code: "").count, shop.items.where.not(shop_code: "").count, shop.items.where(shop_code: "A").count
    puts shop.items.where(kind: :big).count, shop.items.where.not(kind: "big").count, shop.items.where(kind: "b").count, shop.items.where.not(kind: "b").count
    # the owner's key again, and another's
    puts shop.items.where(shop_id: shop.id).count, shop.items.where(shop_id: b.id).count, shop.items.where(shop: a).count
  end
end

puts "== the owner"
p Shop.new(name: "new").items.order(:id).to_a, Shop.new.items.listed.count, Shop.new.items.where(price: 1).exists?
moved = Shop.find(a.id)
p moved.items.order(:id).first.name
moved.id = b.id
p moved.items.order(:id).first.name
p Shop.find(b.id).tap { |s| s.code = "A" }.coded.order(:id).first.name
p Shop.new(code: nil).coded.order(:id).to_a

puts "== loaded, and added to"
shop = Shop.find(a.id)
shop.items.load
shop.items.build(name: "unsaved")
puts shop.items.order(:id).to_a.size, shop.items.listed.count, shop.items.size
Item.create!(name: "late", shop_id: a.id, price: 50)
puts shop.items.by_price.first.name, shop.items.order(:id).last.name

puts "== strict loading"
strict = Shop.find(a.id).tap(&:strict_loading!)
p strict.items.order(:id).first.strict_loading?
begin
  strict.items.order(:id).first.parts.to_a
rescue => e
  puts e.class
end
plus = Shop.find(a.id).tap { |s| s.strict_loading!(mode: :n_plus_one_only) }
p plus.items.order(:id).first.strict_loading?, plus.items.order(:id).limit(1).to_a[0].strict_loading_mode

puts "== scoping"
Item.where(price: 1).scoping { puts names.(a.items.order(:id).to_a), a.items.listed.count }
puts a.items.listed.count
p Item.where(price: 2).scoping { a.items.where(listed: true).pluck(:name) }

puts "== callbacks"
class Item
  after_find { |i| Floor.found += [[i.name, i.association(:shop).loaded?]] if Floor.found }
end
Floor.found = []
a.items.order(:id).limit(2).to_a
a.inversed.order(:id).first
p Floor.found
Floor.found = nil

begin
  a.items.where(nowhere: 1).to_a
rescue ActiveRecord::StatementInvalid => e
  puts e.class
end

puts "== an unsaved change of the owner's, and the query cache"
Item.cache do
  2.times { a.items.listed.order(:id).limit(2).to_a }
  a.items.order(:id).first.update!(name: "renamed")
  puts a.items.listed.order(:id).limit(2).to_a.first.name
end

puts "== with a block"
2.times do
  # (found again: one that created a record through the association keeps Rails' scope)
  [a, b].map { |s| Shop.find(s.id) }.each do |shop|
    seen = []
    shop.items.order(:id).each { |i| seen << i.name }
    shop.items.listed.order(:id).limit(2).each_with_index { |i, n| seen << [i.name, n] }
    p seen, shop.items.by_price.map(&:price), shop.items.where(listed: false).order(:id).map { |i| [i.name, i.shop.name] }
    p shop.items.where(price: 1).order(:id).to_h { |i| [i.name, i.price] }, shop.items.listed.order(:id).group_by(&:price).keys, shop.items.order(:id).index_by(&:name).size
    p shop.items.order(:id).each_with_object([]) { |i, l| l << i.id if i.price > 4 }.size, shop.items.where(price: 99).order(:id).each { |i| p i }.to_a
    p shop.items.order(:id).each { |i| i.name = "x" }.map(&:name).uniq, Item.where(shop_id: shop.id).order(:id).filter_map { |i| i.name if i.price == 2 }
    p shop.own.order(:id).map(&:price), Item.order(price: :desc).limit(2).sort_by(&:name).map(&:price)
    p shop.items.order(:id).each_with_index.map { |i, n| n }.last
  end
end

puts "== defined again"
again = ->(s) { [names.(s.items.order(:id).limit(3).to_a), s.items.listed.count].inspect }
class Shop
  has_many :items, -> { where("price > 3") }
end
puts again.(Shop.find(a.id))
class Shop
  has_many :items, primary_key: :code, foreign_key: :shop_code
end
puts again.(Shop.find(a.id))
class Shop
  has_many :items
end
puts again.(Shop.find(a.id))

puts "== the SQL"
Floor.asked = []
a.items.listed.order(:id).limit(3).to_a
a.items.where.not(price: 2).order(:id).first
a.items.where(name: "x").exists?
a.items.by_price.pluck(:name)
a.items.listed.count
a.notes.where(text: "x").last
Floor.asked.each { |q| puts q.inspect }

# (RuBEAM's own: were statements kept, or did all of this run as written?)
if RUBY_ENGINE == "rubeam"
  statements = Item.schema_context.find_by_statement_cache[true]
  # (one that isn't kept is there too, as [])
  kept = statements.keys.select { |key| statements[key]&.any? }.map(&:inspect).select { |key| key.include?(":through") }
  missing = ["listed.order(:id).limit(3).:to_a", "by_price.:to_a", "where(listed:).order(:id).:records", "where(price:).:count"].reject { |chain| kept.any? { |key| key.include?(chain) } }
  puts "not kept: #{missing}" if missing.any?
end
