ActiveRecord::Schema[8.2].define(version: 1) do
  create_table "shops", force: :cascade do |t|
    t.string "name"
    t.string "slug"
    t.integer "city_id"
  end

  create_table "products", force: :cascade do |t|
    t.integer "shop_id"
    t.string "name"
    t.integer "price"
    t.boolean "listed", default: true
    t.datetime "created_at"
  end

  create_table "reviews", force: :cascade do |t|
    t.integer "product_id"
    t.string "author"
    t.integer "stars"
    t.string "body"
  end
end
