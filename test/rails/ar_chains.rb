# Relations built link by link, each written several times with other values:
# their SQL, what they find, and what reads them on the way
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:authors) { |t| t.string :name; t.integer :rank }
  create_table(:posts) do |t|
    t.string :title
    t.string :type
    t.integer :author_id
    t.integer :state, default: 0
    t.integer :votes, limit: 4
    t.boolean :live
    t.json :info
    t.text :words
    t.decimal :price, precision: 8, scale: 2
    t.datetime :sent_at
  end
end
class Author < ActiveRecord::Base
  has_many :posts
  has_many :top, -> { where(votes: 5).order(votes: :desc) }, class_name: "Post"
end
class Post < ActiveRecord::Base
  belongs_to :author, optional: true
  alias_attribute :name, :title
  serialize :words, coder: JSON
  normalizes :title, with: ->(t) { t.strip.downcase }
  scope :by, ->(v) { where(votes: v) }
end
class News < Post; end
class Hidden < ActiveRecord::Base
  self.table_name = "posts"
  default_scope { where(live: true) }
end

a, b = Author.create!(name: "ann", rank: 1), Author.create!(name: "bob", rank: 2)
8.times { |i| (i == 7 ? News : Post).create!(title: "t#{i}", author: i.even? ? a : b, votes: i, live: i % 3 == 0, words: ["w#{i}"], price: i + 0.5, sent_at: Time.utc(2026, 1, i + 1)) }

def show(what, r) = puts("#{what}: #{r.to_sql}\n  #{r.map(&:id).inspect} #{r.where_values_hash.inspect}")
def try(what)
  puts "#{what}: #{yield.inspect}"
rescue => e
  puts "#{what}: #{e.class}"
end

2.times do |i|
  show "integer", Post.where(votes: i + 1)
  show "as text", Post.where(votes: (i + 1).to_s)
  show "float", Post.where(price: i + 0.5)
  show "boolean", Post.where(live: i == 0)
  show "nil", Post.where(votes: nil)
  show "symbol", Post.where(title: :"t#{i}")
  show "string key", Post.where("title" => "t#{i}")
  show "normalized", Post.where(title: " T#{i} ")
  show "alias", Post.where(name: "t#{i}")
  show "two", Post.where(live: true, votes: i * 3)
  show "two, turned", Post.where(votes: i * 3, live: true)
  show "twice", Post.where(votes: i).where(votes: i)
  show "against itself", Post.where(votes: i).where(votes: i + 1)
  show "serialized", Post.where(words: ["w#{i}"])
  show "time", Post.where(sent_at: Time.utc(2026, 1, i + 1))
  show "time as text", Post.where(sent_at: "2026-01-0#{i + 1}")
  show "array", Post.where(votes: [i, i + 1])
  show "range", Post.where(votes: i..i + 1)
  show "record", Post.where(author: i == 0 ? a : b)
  show "key of a record", Post.where(author_id: i == 0 ? a : b)
  show "association", (i == 0 ? a : b).posts.where(votes: i + 2).order(:title)
  show "association's scope", (i == 0 ? a : b).top.where(live: false)
  show "join", Post.joins(:author).where(authors: { rank: i + 1 }, votes: i + 2)
  show "dotted", Post.joins(:author).where("authors.rank" => i + 1)
  show "merge", Post.joins(:author).where(votes: i + 1).merge(Author.where(rank: i + 1).order(:name))
  show "merge the same", Post.where(votes: 1).merge(Post.where(votes: i + 2))
  show "or", Post.where(votes: i).or(Post.where(votes: i + 4))
  show "not", Post.where(live: true).where.not(votes: i)
  show "rewhere", Post.where(votes: 1).rewhere(votes: i + 2)
  show "unscope", Post.where(votes: 1, live: true).unscope(where: :votes).where(votes: i * 3)
  show "subclass", News.where(votes: 6 + i)
  show "default scope", Hidden.where(votes: 3 * i)
  show "scope", Post.by(i).order(:id)
  show "subquery", Post.where(author_id: Author.where(rank: i + 1).select(:id)).order(id: :desc)
  show "from an alias", Post.from(Post.where(votes: i), :posts).where(live: true)
  show "order", Post.order(:live, :id).limit(i + 2)
  show "order, both ways", Post.order(live: :desc, id: :asc).offset(i).limit(3)
  show "order twice", Post.order(:live).order(id: :desc).order(:live).limit(3)
  show "reorder", Post.order(:live).reorder(:votes).limit(2)
  show "reverse", Post.order(:live, id: :desc).reverse_order.limit(2)
  show "order, text", Post.order("votes DESC").limit(2)
  show "order, alias", Post.order(:name).limit(2)
  show "order, group", Post.group(:live).order(:live).select("live, MIN(id) AS id")
  try("too big") { Post.where(votes: 2**70).to_a }
  try("no column") { Post.where(nope: i).to_a }
  try("order, no way") { Post.order(id: :sideways) }
  try("order, nothing") { Post.order }
  try("new from it") { Post.where(votes: 40 + i, title: "Made").new.attributes.compact }
  try("first or create") { Post.where(votes: 50 + i).first_or_create!(title: "x").votes }
  try("equal") { [Post.where(votes: i) == Post.where(votes: i).to_a, Post.where(votes: i).where_clause == Post.where(votes: i).where_clause, Post.where(votes: i).where_clause == Post.where(votes: i + 1).where_clause] }
  try("scoping") { Post.where(votes: i).scoping { [Post.count, Post.where(live: true).to_sql] } }
  try("loaded") { r = Post.where(votes: i).load; [r.loaded?, r.where(live: true).loaded?, r.size] }
end

# the table and the model changed since
show "before", Post.where(price: 1.5)
ActiveRecord::Schema.define { change_column :posts, :price, :string; add_column :posts, :late, :integer }
Post.reset_column_information
show "after", Post.where(price: 1.5)
show "added", Post.where(late: 3).or(Post.where(late: nil)).order(:late, :id).limit(1)

# find's statements too
puts "find_by: #{Post.find_by(price: "2.5")&.id.inspect}"
ActiveSupport::Notifications.subscribe("sql.active_record") { |e| puts "  #{e.payload[:type_casted_binds].inspect}" if e.payload[:name] == "Post Load" }
Post.find_by(votes: 2)
ActiveRecord::Schema.define { change_column :posts, :votes, :string }
Post.reset_column_information
Post.find_by(votes: 2)
