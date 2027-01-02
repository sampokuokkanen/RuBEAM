# Rails' own column types, changed by the program: their methods are asked for each value, not only for a subclass's
require "active_record"
# a table written by an older program: booleans are "t" and "f", names are in capitals, prices in tens
module Capitals
  def serialize(value)
    value = super
    value.is_a?(String) ? value.upcase : value
  end

  def deserialize(value) = super&.downcase
end
ActiveModel::Type::String.prepend(Capitals)
module ActiveModel
  module Type
    class Boolean
      def serialize(value) = (v = cast(value)).nil? ? nil : (v ? "t" : "f")
    end
  end
end

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name }
  create_table(:items) { |t| t.integer :shop_id; t.string :name; t.boolean :listed; t.integer :price }
end
class Shop < ActiveRecord::Base
  has_many :items
end
class Item < ActiveRecord::Base
end

c = ActiveRecord::Base.lease_connection
c.execute("INSERT INTO shops (name) VALUES ('S')")
c.execute("INSERT INTO items (shop_id, name, listed, price) VALUES (1, 'ABC', 't', 10), (1, 'DEF', 'f', 20)")
2.times do
  p Item.find_by(name: "abc")&.id, Item.where(name: "def").select(:id).to_a.size, Item.find_by(listed: true)&.id
  p Shop.find(1).items.where(listed: true).count, Shop.find(1).items.where(name: "abc", listed: true).order(:id).first&.id
  p Shop.find(1).items.order(:id).map { |i| [i.name, i.listed, i.price] }, Item.order(:id).pluck(:name, :listed), Item.find(2).name
  p Item.where(price: 20).pluck(:name), Shop.find(1).items.order(:id).pluck(:name), Shop.find_by(name: "s")&.name
end
# (not the boolean: docs/limits.md)
Item.create!(shop_id: 1, name: "ghi", price: 30)
p c.select_rows("SELECT name, price FROM items ORDER BY id"), Item.last.name
Item.last.update!(name: "jkl", price: 31)
p c.select_rows("SELECT name, price FROM items ORDER BY id").last, Item.last.attributes
