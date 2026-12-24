ActiveRecord::Schema[8.2].define(version: 2026_12_05_120000) do
  create_table "posts", force: :cascade do |t|
    t.string "title", default: "x", null: false
    t.column "kind", "enum"
    t.index ["title"], name: "index_posts_on_title"
    t.index "lower(title)", name: "by_lower_title"
    t.check_constraint "votes >= 0", name: "positive"
  end
  create_table "only", id: false, force: :cascade do |t|
    t.bigint "post_id"
  end
  add_foreign_key "only", "posts"
end
