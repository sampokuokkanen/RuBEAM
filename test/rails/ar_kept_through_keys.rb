# The owner's key in kept chains (ar_kept_through.rb): one that the column takes for nil, and that of an association declared again
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name; t.string :code }
  create_table(:items) { |t| t.integer :shop_id; t.string :shop_code; t.string :name; t.boolean :listed; t.integer :price; t.float :weight }
end
class Shop < ActiveRecord::Base
  has_many :items, primary_key: :code, foreign_key: :shop_code
end
class Item < ActiveRecord::Base
  normalizes :shop_code, with: ->(v) { v.strip.empty? ? nil : v }
end
class Store < ActiveRecord::Base
  self.table_name = "shops"
  has_many :goods, foreign_key: :shop_id
end
class Good < ActiveRecord::Base
  self.table_name = "items"
end
c = ActiveRecord::Base.lease_connection
c.execute("INSERT INTO shops (name, code) VALUES ('S', ''), ('T', 'a')")
c.execute("INSERT INTO items (shop_id, shop_code, name) VALUES (1, NULL, 'ABC'), (2, 'a', 'DEF'), (2, '1', 'GHI')")
2.times do
  [1, 2].each do |id|
    shop = Shop.find(id)
    p shop.items.order(:id).to_a.size, shop.items.where(name: "ABC").count, shop.items.find(id).name, shop.items.order(:id).pluck(:name)
  end
end

puts "== declared again"
store = Store.find(1)
p store.goods.order(:id).pluck(:name), store.goods.order(:id).to_a.size
Store.has_many :goods, primary_key: :code, foreign_key: :shop_code
p Store.find(2).goods.order(:id).pluck(:name)
p store.goods.order(:id).pluck(:name), store.goods.order(:id).map(&:name), store.goods.find(1).name
p Store.find(2).goods.order(:id).pluck(:name)

puts "== what the arguments write is there"
store = Store.find(2)
p Good.order(:id).each_with_object((Good.create!(name: "new"); [])) { |good, names| names.push(good.name) }
p store.goods.order(:id).each_with_object((Good.create!(name: "newer", shop_code: "a"); [])) { |good, names| names.push(good.name) }
p store.goods.order(:id).each_with_object({}) { |good, names| names[good.id] = good.name }
