# Scopes called on a model, a relation, an association and each other, with and without a scope in force
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name }
  create_table(:items) { |t| t.integer :shop_id; t.string :name; t.string :type; t.integer :price; t.boolean :listed; t.integer :state, default: 0 }
end
module Totals
  def total = sum(:price)
end
class PriceIs
  def call(x = 1) = Item.where(price: x)
end
class Shop < ActiveRecord::Base
  has_many :items
  scope :named, ->(name) { where(name: name) }
  scope :with_items, -> { joins(:items).merge(Item.listed).distinct }
end
class Item < ActiveRecord::Base
  belongs_to :shop
  LIMIT = 15
  scope :listed, -> { where(listed: true) }
  scope :cheap, ->(max = LIMIT, floor: 0) { where(price: floor..max) }
  scope :maybe, ->(name) { where(name: name) if name }
  scope :chained, -> { listed.cheap.order(:id) }
  scope :by_class_method, -> { above(11) }
  scope :mentions_itself, -> { where(id: Item.where(listed: true).select(:id)) }
  scope :counts, -> { where("price > ?", Item.count) }
  scope :own, -> { order(:price).first_two }
  scope :extended, -> { where(listed: true).extending(Totals) }
  scope :any_args, ->(*names, **more) { where(name: names, **more) }
  scope :redefined, -> { where(price: 1) }
  scope :"odd-name", -> { where(name: "odd") }
  scope :as_callable, PriceIs.new
  enum :state, { fresh: 0, old: 1 }
  def self.above(price) = where("price > ?", price)
  def self.first_two = limit(2)
  def self.plain = where(name: "a")
end
class Gift < Item
  default_scope { order(id: :desc) }
  scope :cheap, ->(max = 10) { where(price: max) }
  def self.maybe(x) = where(name: "gift#{x}")
end
a, b = Shop.create!(name: "a"), Shop.create!(name: "b")
[[a, "a", 10, true], [a, "b", 12, false], [a, "c", 20, true], [b, "a", 14, true], [b, "odd", 1, nil]].each { |s, n, p, l| Item.create!(shop: s, name: n, price: p, listed: l) }
Gift.create!(shop: a, name: "gift1", price: 10, listed: true)
Gift.create!(shop: b, name: "x", price: 11, listed: false)

def show(label, relation) = puts("#{label}: #{relation.respond_to?(:to_sql) ? relation.to_sql : relation.inspect} #{relation.respond_to?(:ids) ? relation.ids : nil}")
[["model", Item], ["all", Item.all], ["relation", Item.where.not(name: "c")], ["association", a.items], ["ordered association", a.items.order(:price)], ["gifts", Gift], ["gift relation", Gift.where(listed: true)], ["none", Item.none]].each do |label, on|
  puts "== #{label}"
  show "listed", on.listed
  show "cheap", on.cheap
  show "cheap 2", on.cheap(12, floor: 11) unless label.include?("gift")
  show "maybe nil", on.maybe(nil)
  show "maybe", on.maybe("a")
  show "chained", on.chained
  show "class method", on.by_class_method
  show "itself", on.mentions_itself
  show "counts", on.counts
  show "own", on.own
  show "extended", on.extended
  p on.extended.total
  show "any args", on.any_args("a", "b", price: 10)
  show "odd", on.public_send(:"odd-name")
  show "callable", on.as_callable(14)
  show "enum", on.fresh.not_old
  show "plain", on.plain
  show "two", on.listed.cheap(20).maybe("a")
  p on.listed.count, on.listed.exists?(name: "a"), on.cheap.pluck(:name)
end

puts "== within a scope in force"
Item.where(name: "a").scoping do
  show "model", Item.listed
  show "relation", Item.where(price: 10).listed
  show "itself", Item.mentions_itself
  show "unscoped", Item.unscoped.listed
  show "association", a.items.listed
  show "gift", Gift.listed
end
show "after", Item.listed
Item.listed.scoping { show "listed in force", Item.cheap; show "and a relation", Item.order(:name).cheap; show "counts", Item.all.counts }
Item.unscoped { show "unscoped block", Item.listed }
begin
  Item.listed.scoping { raise "x" }
rescue => e
  show "after #{e.message}", Item.all
end

puts "== the rest"
p Shop.with_items.ids, Shop.named("a").with_items.to_a.size, Shop.where(id: 1).named("b").ids
r = Item.where(listed: true)
r.cheap
show "unchanged", r
item = r.where(name: "made").maybe("made").create!(shop: a, price: 3)
p item.attributes.slice("name", "listed", "price")
p a.items.listed.is_a?(ActiveRecord::AssociationRelation), a.items.listed.is_a?(ActiveRecord::Associations::CollectionProxy)
p a.items.listed.build(name: "built").attributes.slice("shop_id", "listed"), a.items.listed.new.shop == a
begin
  Item.all.missing_scope
rescue NoMethodError => e
  p e.name
end
Item.define_singleton_method(:redefined) { where(price: 2) }
show "redefined", Item.all.redefined
Item.scope :late, -> { where(price: 3) }
show "late", Item.where(listed: true).late
p Item.all.respond_to?(:listed), Shop.all.respond_to?(:listed), Item.all.listed.is_a?(ActiveRecord::Relation)

puts "== a scope's block that puts another in force"
class Item
  scope :nested, -> { Item.where(name: "b").scoping { where(price: 10) } }
  scope :nested_own, -> { where(price: 1).scoping { cheap } }
  scope :itself, -> { self }
  scope :secret, -> { where(listed: true) }
  private_class_method :secret
end
show "nested", Item.where(name: "a").nested
show "and after", Item.where(name: "a").nested.where(listed: true)
show "nested, its own", Item.where(name: "a").nested_own
show "itself", Item.where(name: "a").itself
show "itself, and after", Item.where(name: "a").itself.listed
begin
  Item.all.secret
rescue NoMethodError => e
  p e.name
end
