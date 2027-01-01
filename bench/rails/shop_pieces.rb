# What the pages of shop.rb are made of, one call at a time: ns each, best of 5 rounds, in a view of its own
#   RUBEAM_SCHEMA_CACHE=bench/rails/shop/db/schema.rb ./rubeam --compile --views bench/rails/shop/app/views <-I flags> bench/rails/shop_pieces.rb
# (PIECE=<text> for those with it in their name)
ENV["DATABASE_URL"] = "sqlite3:#{ENV["SHOP_DB"] || "/tmp/rubeam_shop_pieces.db"}"
require_relative "shop/config/environment"

ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops, force: true) { |t| t.string :name; t.string :slug; t.integer :city_id }
  create_table(:products, force: true) { |t| t.integer :shop_id; t.string :name; t.integer :price; t.boolean :listed, default: true; t.datetime :created_at }
end
shop = Shop.create!(name: "Shop <1>", slug: "shop-1")
20.times { |i| shop.products.create!(name: "Product #{i} & co", price: 100 + i, created_at: Time.utc(2026, 1, 1)) }

class PiecesController < ApplicationController
  def visits = 1
end
class LocalePiecesController < PiecesController
  def default_url_options = { locale: "ja" }
end
def view(controller = PiecesController.new)
  controller.request = ActionDispatch::Request.new("REQUEST_METHOD" => "GET", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http", "SERVER_NAME" => "localhost", "SERVER_PORT" => "80")
  controller.view_context
end

# (each in a thread of its own, as a request runs, with its own view and records)
def piece(name)
  return if ENV["PIECE"] && !name.include?(ENV["PIECE"])
  best = Thread.new do
    v = name.include?("locale by default") ? view(LocalePiecesController.new) : view
    shop = Shop.first
    products = shop.products.order(:id).to_a
    yield(v, shop, products)
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    50.times { yield(v, shop, products) }
    once = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) / 50
    n = (0.05 / once).ceil.clamp(10, 100_000)
    (ENV["ROUNDS"] || 5).to_i.times.map do
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      n.times { yield(v, shop, products) }
      (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1_000_000_000 / n
    end.min
  end.value
  puts "#{name.ljust(44)} #{best.round}"
end

piece("shop_path(shop)") { |v, shop, products| v.shop_path(shop) }
piece("shop_product_path(shop, product)") { |v, shop, products| v.shop_product_path(shop, products[0]) }
piece("shop_path(shop, page: 2)") { |v, shop, products| v.shop_path(shop, page: 2) }
piece("guide_path(product), locale by default") { |v, shop, products| v.guide_path(products[0]) }
piece("guide_path(product, locale:)") { |v, shop, products| v.guide_path(products[0], locale: "en") }
piece("link_to text, path") { |v, shop, products| v.link_to("Shops", "/shops") }
piece("link_to text, path, class:") { |v, shop, products| v.link_to("Shops", "/shops", class: "about") }
piece("link_to text, path, class:, data:") { |v, shop, products| v.link_to("Shops", "/shops", class: "about", data: { id: 5 }) }
piece("link_to text, path helper") { |v, shop, products| v.link_to(products[0].name, v.shop_product_path(shop, products[0])) }
piece("tag.a") { |v, shop, products| v.tag.a("x", href: "/x") }
piece("content_tag") { |v, shop, products| v.content_tag(:a, "x", href: "/x") }
piece("number_to_currency") { |v, shop, products| v.number_to_currency(products[0].price) }
piece("number_with_delimiter") { |v, shop, products| v.number_with_delimiter(12345) }
piece("pluralize") { |v, shop, products| v.pluralize(3, "star") }
piece("created_at.strftime") { |v, shop, products| products[0].created_at.strftime("%Y-%m-%d") }
piece("csrf_meta_tags") { |v, shop, products| v.csrf_meta_tags }
piece("render the product partial, 1") { |v, shop, products| v.render(partial: "products/product", collection: [products[0]], as: :product, locals: { shop: shop }) }
piece("render the product partial, 20") { |v, shop, products| v.render(partial: "products/product", collection: products, as: :product, locals: { shop: shop }) }
piece("20 products from the database") { |v, shop, products| shop.products.listed.order(:id).limit(20).to_a }
piece("Shop.find") { |v, shop, products| Shop.find(shop.id) }
piece("shop.products, a relation") { |v, shop, products| shop.products.listed.order(:id).limit(20) }
piece("20 products, not through the shop") { |v, shop, products| Product.where(shop_id: shop.id).order(:id).limit(20).to_a }
piece("1 product through the shop") { |v, shop, products| shop.products.listed.order(:id).limit(1).to_a }
piece("20 products, only through the shop") { |v, shop, products| shop.products.limit(20).to_a }
piece("20 names") { |v, shop, products| products.each { |x| x.name } }
piece("translate a format") { |v, shop, products| I18n.translate(:"number.format", locale: nil, default: {}) }
piece("number_to_rounded") { |v, shop, products| ActiveSupport::NumberHelper.number_to_rounded(products[0].price, precision: 2) }
piece("BigDecimal(101)") { |v, shop, products| BigDecimal(products[0].price) }
piece("BigDecimal#round, to_s") { |v, shop, products| BigDecimal("101.5").round(2).to_s("F") }
piece("shop.to_param") { |v, shop, products| shop.to_param }
piece("url_options") { |v, shop, products| v.url_options }
