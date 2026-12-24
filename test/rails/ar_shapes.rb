# Queries of the same shape with other values, run twice and more (Corundum keeps
# their SQL by shape), and shapes that look alike but aren't
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:authors) { |t| t.string :name; t.string :type }
  create_table(:posts) { |t| t.string :title; t.integer :author_id; t.integer :votes; t.datetime :at; t.boolean :open }
  create_table(:comments) { |t| t.string :body; t.integer :post_id }
end

module Floor
  @at = 0
  class << self; attr_accessor :at; end
end
class Author < ActiveRecord::Base
  has_many :posts
  has_many :liked, -> { where("votes > #{Floor.at}") }, class_name: "Post"
end
class Writer < Author; end
class Post < ActiveRecord::Base
  belongs_to :author, optional: true
  has_many :comments
  scope :by, ->(who) { where(author_id: who) }
  scope :newest, ->(n = 2) { order(id: :desc).limit(n) }
end
class Comment < ActiveRecord::Base
  default_scope { where("comments.id > #{Floor.at}") }
  belongs_to :post
end

a = Author.create!(name: "ann")
b = Writer.create!(name: "bo")
6.times { |i| Post.create!(title: "t#{i}", author: i.even? ? a : b, votes: i, at: Time.utc(2026, 1, i + 1), open: i < 3) }
Post.all.each { |x| Comment.create!(post: x, body: "c#{x.id}") }

ActiveSupport::Notifications.subscribe("sql.active_record") do |_, _, _, _, payload|
  puts "  #{payload[:sql]} #{payload[:type_casted_binds].inspect}" unless payload[:name] == "SCHEMA"
end

def ids(title)
  puts title
  p yield.map(&:id)
end

2.times do |i|
  ids("hash") { Post.where(author_id: i + 1, votes: i) }
  ids("the same value twice") { Post.where(author_id: 1, votes: 1) }
  ids("other order") { Post.where(votes: i, author_id: i + 1) }
  ids("nil") { Post.where(author_id: i.zero? ? nil : 1) }
  ids("too big") { Post.where(author_id: i.zero? ? 2**80 : 2) }
  ids("cast") { Post.where(author_id: "#{i + 1}", open: i.zero?) }
  ids("array") { Post.where(id: [1, 2 + i]) }
  ids("empty array") { Post.where(id: i.zero? ? [] : [1]) }
  ids("range") { Post.where(votes: i..4) }
  ids("open range") { Post.where(votes: (i + 3)..) }
  ids("sql") { Post.where("votes = ? OR title = ?", i, "t#{i + 3}") }
  ids("sql, swapped") { Post.where("votes < :b AND id > :a", a: i, b: 3) }
  ids("sql, array") { Post.where("id IN (?)", [1] * (i + 1) + [4]) }
  ids("sql, text") { Post.where("votes = #{i}") }
  ids("sql, time") { Post.where("at < ?", Time.utc(2026, 1, 2 + i)) }
  ids("limit") { Post.order(:id).limit(i + 1).offset(i) }
  ids("limit, the value of a condition") { Post.where(votes: 1).limit(1).offset(0) }
  ids("limit nil") { Post.order(:id).limit(i.zero? ? nil : 1) }
  ids("scopes") { Post.by(i + 1).newest(i + 1) }
  ids("not") { Post.where.not(votes: i).where.not(author_id: 2) }
  ids("or") { Post.where(votes: i).or(Post.where(votes: 5)) }
  ids("join") { Post.joins(:author).where(authors: { name: i.zero? ? "ann" : "bo" }) }
  ids("left join") { Post.left_joins(:comments).where(comments: { id: i + 1 }) }
  Floor.at = i * 2
  ids("join of a scope that changes") { Author.joins(:liked).order(:id) }
  ids("a default scope that changes") { Comment.order(:id) }
  ids("sti") { [Author, Writer][i].order(:id) }
  ids("preload") { Post.includes(:author).where(votes: i) }
  ids("readonly") { Post.where(votes: i).readonly }
  p Post.where(votes: i).readonly.first.readonly?
  p Post.where(votes: i).first.title, Post.where(author_id: i + 1).last.title, Post.find_by("votes = ?", i).title
  ids("association") { a.posts.where(votes: 2 + i) }
  ids("none") { i.zero? ? Post.none : Post.where(votes: 1) }
  ids("distinct") { Post.where(votes: i).distinct }
  ids("select") { Post.select(:id).where(votes: i) }
  r = Post.where(votes: i)
  p r.to_sql, r.load.to_sql, r.arel.to_sql, r.size, r.reload.size
end

puts "ignored columns"
Post.ignored_columns = ["title"]
ids("ignored") { Post.where(votes: 1) }
Post.ignored_columns = []
ids("not ignored") { Post.where(votes: 1) }
Post.table_name = "comments"
ids("another table") { Post.order(:id).limit(1) }
