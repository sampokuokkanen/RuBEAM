# The tables and records of the shop, the same each time
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shops, force: true) { |t| t.string :name; t.string :slug; t.integer :city_id }
  create_table(:products, force: true) { |t| t.integer :shop_id; t.string :name; t.integer :price; t.boolean :listed, default: true; t.datetime :created_at }
  create_table(:reviews, force: true) { |t| t.integer :product_id; t.string :author; t.integer :stars; t.string :body }
end

now = Time.utc(2026, 1, 1)
5.times do |s|
  shop = Shop.create!(name: "Shop <#{s}>", slug: "shop-#{s}", city_id: s)
  20.times do |i|
    product = shop.products.create!(name: "Product #{s}/#{i} & co", price: 100 + i * 7, created_at: now + i * 3600)
    3.times { |r| product.reviews.create!(author: "user#{r}", stars: 3 + r % 3, body: "Good, #{r}") }
  end
end
