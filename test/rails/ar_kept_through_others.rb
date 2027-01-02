# Chains like those of ar_kept_through.rb with values, scopes and owners that mustn't be answered from a kept statement
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name }
  create_table(:items) { |t| t.integer :shop_id; t.string :name; t.integer :price; t.integer :stars, limit: 1; t.integer :state, limit: 1; t.boolean :listed, default: true }
end
class Setting
  class << self
    attr_accessor :price, :found
  end
end
module Priced
  extend ActiveSupport::Concern
  included { scope :priced, -> { where("price < ?", Setting.price) } }
end
module Hooked
  def self.included(base)
    base.class_eval { scope :hooked, -> { where("price < ?", Setting.price) } }
  end
end
class Shop < ActiveRecord::Base
  has_many :items
  has_many :swapped, class_name: "Item"
end
class Item < ActiveRecord::Base
  belongs_to :shop, optional: true
  enum :state, { fresh: 0, sold: 1 }
  scope :cheap, -> { where(price: 1) }
  scope :cheap, -> { where("price < ?", Setting.price) }
  scope :priced, -> { where(price: 1) }
  scope :listed, -> { where(listed: true) }
  scope :hooked, -> { where(price: 1) }
  scope :opened, -> { where(price: 1) }
  scope :called, -> { where(price: 1) }
  scope :sent, -> { where(price: 1) }
  include Priced
  include Hooked
  after_find { |i| raise RangeError, "found" if Setting.found }
  def self.find_by_sql(*) = raise("not asked")
end

Item.class_eval do
  scope :opened, -> { where("price < ?", Setting.price) }
end
Item.scope :called, -> { where("price < ?", Setting.price) }
Item.send(:scope, :sent, -> { where("price < ?", Setting.price) })

shops = %w[a b].map { |n| Shop.create!(name: n).tap { |s| 3.times { |i| s.items.create!(name: "#{n}#{i}", price: i, stars: i, state: :fresh) } } }.map { |s| Shop.find(s.id) }

puts "== what a column can't hold"
long, big = "99999999999999999999", 300
2.times do
  shops.each do |s|
    p s.items.where.not(price: long).count, s.items.where.not(stars: big).pluck(:name), s.items.where.not(stars: "300").exists?, s.items.where.not(state: 300).count
    p s.items.where.not(stars: big, price: 1).count, s.items.where(stars: big).count, s.items.where(price: long).order(:id).to_a, s.items.where.not(stars: 1).count
  end
  p Item.where.not(price: long).count, Item.where.not(stars: big).count, Item.where.not(stars: big).map { |i| i.name }
end

puts "== a scope defined again"
[1, 2, 3].each do |price|
  Setting.price = price
  p shops.map { |s| [s.items.cheap.count, s.items.priced.count, s.items.cheap.order(:id).map(&:name)] }, Item.cheap.count, Item.priced.order(:id).first&.name
  p shops.map { |s| [s.items.hooked.count, s.items.opened.count, s.items.called.count, s.items.sent.count] }, [Item.hooked.count, Item.opened.count, Item.called.count, Item.sent.count]
end

puts "== the key of the first use"
moved = Shop.find(1)
names = [moved.swapped.order(:id).first.name]
moved.id = 2
names << moved.swapped.first.name << moved.swapped.order(:id).first.name
p names

puts "== callbacks"
Setting.found = true
[-> { Shop.find(1).items.order(:id).to_a.size }, -> { Shop.find(1).items.listed.first }, -> { Item.where(price: 1).to_a }].each do |f|
  p f.call
rescue RangeError => e
  puts e.message
end
Setting.found = nil

# (RuBEAM's own: were statements kept, or did all of this run as written?)
if RUBY_ENGINE == "rubeam"
  statements = Item.schema_context.find_by_statement_cache[true]
  # (one that isn't kept is there too, as [])
  kept = statements.keys.select { |key| statements[key]&.any? }.map(&:inspect).select { |key| key.include?(":through") }
  missing = ["listed.:first", "order(:id).:to_a", "not(stars:).:count"].reject { |chain| kept.any? { |key| key.include?(chain) } }
  puts "not kept: #{missing}" if missing.any?
end
