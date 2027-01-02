# Values bound to a kept statement: integers, strings and booleans as they are, and those that have to be cast, encoded
# or refused (RuBEAM.Native.Record.bind, casted_binds)
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name; t.string :code }
  create_table(:items) { |t| t.integer :shop_id; t.integer :region; t.string :name; t.text :body; t.boolean :listed; t.float :weight; t.decimal :price; t.date :day; t.binary :data; t.string :shop_code }
  create_table(:places) { |t| t.integer :region; t.integer :number }
  create_table(:visits) { |t| t.integer :region; t.integer :place_id; t.string :who }
end
class Shop < ActiveRecord::Base
  has_many :items
  has_many :coded, class_name: "Item", primary_key: :code, foreign_key: :shop_code
end
class Item < ActiveRecord::Base
  belongs_to :shop, optional: true
  belongs_to :by_code, class_name: "Shop", primary_key: :code, foreign_key: :shop_code, optional: true
end
class Place < ActiveRecord::Base
  query_constraints :region, :id
  has_many :visits
  has_many :plain, class_name: "Visit", foreign_key: :place_id, primary_key: :id
end
class Visit < ActiveRecord::Base
end

shop = Shop.create!(name: "s", code: "A é")
other = Shop.create!(name: "o", code: "")
i = shop.items.create!(name: "é", body: "long", listed: true, weight: 1.5, price: 2, day: Date.new(2026, 1, 2), data: "\xFF".b, shop_code: "A é")
shop.items.create!(name: "", listed: false, shop_code: "")
shop.items.create!(name: "1", listed: nil, weight: 2)
Floor = Class.new { class << self; attr_accessor :asked; end }
ActiveSupport::Notifications.subscribe("sql.active_record") { |*, p| Floor.asked = [p[:sql][/WHERE.*/], p[:type_casted_binds], p[:binds].map { |b| [b.name, b.value.class] }] }
show = ->(what) { p what, Floor.asked }

2.times do
  show.(Item.find_by(name: "é")&.id)
  show.(Item.find_by(name: "")&.id)
  show.(Item.find_by(name: 1)&.id)
  show.(Item.find_by(name: :é)&.id)
  show.(Item.find_by(name: true)&.id)
  show.(Item.find_by(body: "long")&.id)
  show.(Item.find_by(listed: true)&.id)
  show.(Item.find_by(listed: false)&.id)
  show.(Item.find_by(listed: "f")&.id)
  show.(Item.find_by(listed: 0)&.id)
  show.(Item.find_by(listed: 1, name: "é")&.id)
  show.(Item.find_by(weight: 2)&.id)
  show.(Item.find_by(weight: "1.5")&.id)
  show.(Item.find_by(price: 2)&.id)
  show.(Item.find_by(day: Date.new(2026, 1, 2))&.id)
  show.(Item.find_by(day: "2026-01-02")&.id)
  show.(Item.find_by(shop_id: "1")&.id)
  show.(Item.find_by(shop_id: true)&.id)
  show.(Item.find_by(id: i.id.to_s)&.id)
  show.(Item.find_by(id: 2**40)&.id)
  show.(Item.where(listed: true, name: "é").order(:id).to_a.size)
  show.(Item.where(listed: false).count)
  show.(Item.where(name: "nothing\0here").count)
  show.(shop.items.where(listed: true).order(:id).pluck(:name))
  show.(shop.items.find(i.id).name)
  show.(Shop.find(shop.id).items.to_a.size)
  show.(Shop.find(shop.id).coded.to_a.map(&:name))
  show.(Shop.find(other.id).coded.to_a.map(&:name))
  show.(Shop.find(shop.id).coded.order(:id).first.name)
  show.(Item.find(i.id).shop.name)
  show.(Item.find(i.id).by_code.name)
  show.(Shop.new(code: "A é").coded.to_a.size)
end
p Item.find_by(name: "abc".b)&.id

puts "== more than one key"
place = Place.create!(region: 1, number: 5)
Visit.create!(region: 1, place_id: place.id, who: "a")
Visit.create!(region: 2, place_id: place.id, who: "b")
2.times do
  found = Place.find(place.id)
  p found.visits.to_a.map(&:who), found.visits.order(:id).to_a.map(&:who), found.visits.where(who: "b").count, found.plain.order(:id).map(&:who)
  p Floor.asked, found.visits.find(1).who
end
