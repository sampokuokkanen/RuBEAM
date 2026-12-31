# A record loaded through an association has its owner: what looks at that, and what changes it
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops) { |t| t.string :name; t.integer :products_count, default: 0 }
  create_table(:products) { |t| t.integer :shop_id; t.string :name; t.string :type }
  create_table(:reviews) { |t| t.integer :product_id; t.string :text }
  create_table(:labels) { |t| t.integer :product_id; t.string :text }
end

class Shop < ActiveRecord::Base
  has_many :products, inverse_of: :shop
  has_many :reviews, through: :products
end

class Product < ActiveRecord::Base
  belongs_to :shop, counter_cache: true
  has_many :reviews
  has_one :label
  after_find { (LOG << "#{name}: #{association(:shop).loaded?}") if name == "found" }
  validates :name, presence: true
end

class Special < Product
end

class Review < ActiveRecord::Base
  belongs_to :product
end

class Label < ActiveRecord::Base
  belongs_to :product
end

LOG = Queue.new
QUERIES = Queue.new
ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| QUERIES << payload[:sql] unless payload[:name] == "SCHEMA" }

def queries(what)
  QUERIES.clear
  result = yield
  puts "#{what}: #{result.inspect} (#{QUERIES.size})"
end

shop = Shop.create!(name: "one")
other = Shop.create!(name: "two")
3.times { |i| shop.products.create!(name: "p#{i}") }
Special.create!(name: "s", shop: shop)
Product.create!(name: "elsewhere", shop: other)
Product.all.each { |x| x.reviews.create!(text: "r#{x.name}"); Label.create!(product: x, text: "l") }
shop = Shop.find(shop.id)

2.times do
  queries("relation") { shop.products.order(:id).map { |x| x.shop.name } }
  queries("loaded") { shop.products.to_a.map { |x| [x.class.name, x.shop.equal?(shop), x.association(:shop).loaded?] } }
end
queries("first") { shop.products.first.shop.name }
queries("find_by") { shop.products.find_by(name: "p1").shop.name }
queries("without the key") { shop.products.select(:id, :name).order(:id).map { |x| x.association(:shop).loaded? } }
queries("preloaded") { Shop.order(:id).includes(:products).flat_map { |s| s.products.map { |x| [x.name, x.shop.name] } } }
queries("eager") { Shop.order(:id).eager_load(:products).flat_map { |s| s.products.map { |x| [x.name, x.shop.name] } } }
queries("has_one") { Product.order(:id).limit(2).map { |x| x.label.product.equal?(x) } }
queries("reviews") { shop.products.order(:id).first.reviews.to_a.map { |r| [r.product.name, r.product.shop.name] } }

x = shop.products.order(:id).first
p x.association_cached?(:shop), x.association_cached?(:reviews)
queries("another key") { x.shop_id = other.id; x.shop.name }
x = shop.products.order(:id).first
queries("another key and back") { x.shop_id = other.id; x.shop_id = shop.id; x.shop.name }
x = shop.products.order(:id).first
queries("another owner") { x.shop = other; [x.shop.name, x.shop_id, x.changed] }
x = shop.products.order(:id).first
queries("reloaded") { x.reload; x.association(:shop).loaded? }
queries("asked again") { x.shop.name }
x = shop.products.order(:id).first
queries("dup") { d = x.dup; [d.association(:shop).loaded?, d.shop.name] }
x = shop.products.order(:id).first
queries("clone") { x.clone.shop.name }
x = shop.products.order(:id).first
queries("becomes") { x.becomes(Special).shop.name }
x = shop.products.order(:id).first
queries("saved") { x.update!(name: "changed"); [x.shop.name, x.saved_changes] }
x = shop.products.order(:id).first
queries("reset") { x.association(:shop).reset; x.shop.name }
x = shop.products.order(:id).first
queries("reload_shop") { x.reload_shop.name }
x = shop.products.order(:id).first
queries("destroyed") { x.destroy; [x.shop.name, shop.reload.products_count] }
x = shop.products.order(:id).first
shop.name = "renamed"
queries("the owner's change") { x.shop.name }
queries("built") { b = shop.products.build(name: "b"); [b.shop.equal?(shop), b.shop_id] }
Product.where(id: x.id).update_all(name: "found")
queries("after_find") { shop.products.find(x.id).shop.name }
p LOG.pop, LOG.size
strict = Shop.strict_loading.find(other.id)
begin
  strict.products.order(:id).to_a
rescue ActiveRecord::StrictLoadingViolationError => e
  puts e.message
end
many = Shop.find(other.id).tap { |s| s.strict_loading!(mode: :n_plus_one_only) }
begin
  many.products.to_a.first.reviews.to_a
rescue ActiveRecord::StrictLoadingViolationError => e
  puts e.message
end
p shop.products.order(:id).map(&:strict_loading?)
p Marshal.load(Marshal.dump(shop.products.order(:id).first)).shop.name
p shop.products.order(:id).first.inspect
