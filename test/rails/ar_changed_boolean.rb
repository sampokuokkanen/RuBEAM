# One of Rails' own column types opened again in the program's first file, and no other changed (see ar_changed_types.rb)
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name; t.string :code }
  create_table(:items) { |t| t.integer :shop_id; t.string :shop_code; t.string :name; t.boolean :listed; t.integer :price; t.float :weight }
end
module ActiveModel
  module Type
    class Boolean
      def serialize(value) = (v = cast(value)).nil? ? nil : (v ? "t" : "f")
    end
  end
end
class Shop < ActiveRecord::Base
  has_many :items
end
class Item < ActiveRecord::Base
end
c = ActiveRecord::Base.lease_connection
c.execute("INSERT INTO shops (name, code) VALUES ('S', '')")
c.execute("INSERT INTO items (shop_id, name, listed, price, weight) VALUES (1, 'ABC', 't', 10, 1.5), (1, 'DEF', 'f', 20, 2.5)")
2.times { p Item.find_by(listed: true)&.id, Shop.find(1).items.where(listed: false).order(:id).first&.id, Shop.find(1).items.where(listed: true).count }
