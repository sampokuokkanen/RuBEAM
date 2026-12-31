# The owner of a record that a class keeps, read in a thread before and after the program reads more of the record;
# and of one that gets another owner
require "active_record"
DB = File.join(ENV["TMPDIR"] || "/tmp", "rubeam_kept_owner.sqlite3")
[DB, DB + "-wal", DB + "-shm"].each { |f| File.delete(f) if File.exist?(f) }
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: DB, pool: 5)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name }
  create_table(:makers) { |t| t.string :name }
  create_table(:products) { |t| t.integer :shop_id; t.integer :maker_id; t.string :name }
end
class Shop < ActiveRecord::Base
  has_many :products, inverse_of: :shop
end
class Maker < ActiveRecord::Base
end
class Product < ActiveRecord::Base
  belongs_to :shop
  belongs_to :maker
  def self.featured = @featured ||= Shop.first.tap { |s| s.name = "in memory" }.products.to_a.first
end
QUERIES = Queue.new
ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| QUERIES << payload[:sql] unless payload[:name] == "SCHEMA" }
def queries(what)
  QUERIES.clear
  value = yield
  puts "#{what}: #{value.inspect}, #{QUERIES.size} queries"
end

one, two = Shop.create!(name: "one"), Shop.create!(name: "two")
2.times { |i| Product.create!(name: "p#{i}", shop: one, maker: Maker.create!(name: "m#{i}")) }
Product.featured
read, more = Queue.new, Queue.new
thread = Thread.new do
  Product.featured.shop.name
  read << 1
  more.pop
  queries("in the thread") { [Product.featured.shop.name, Product.featured.shop.name] }
end
read.pop
Product.featured.maker.name
more << 1
thread.join
2.times { Thread.new { queries("another thread") { [Product.featured.shop.name, Product.featured.maker.name] } }.join }

product = Shop.find(one.id).products.first
queries("its owner") { product.shop.name }
product.shop = two
queries("another") { [product.shop.name, product.shop_id, product.association(:shop).loaded?] }
product.shop = nil
queries("none") { [product.shop, product.shop_id] }
product.reload
queries("reloaded") { product.shop.name }
