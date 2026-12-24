# The SQL and binds of common queries (Corundum builds most of them natively,
# Corundum::Native::Arel; CRuby with Rails' visitor).
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :authors, force: true do |t|
    t.string :name
  end
  create_table :posts, force: true do |t|
    t.string :title
    t.integer :votes, default: 0
    t.integer :author_id
  end
end

class Author < ActiveRecord::Base
  has_many :posts
end

class Post < ActiveRecord::Base
  belongs_to :author, optional: true
end

class Legacy < ActiveRecord::Base
  self.table_name = "posts"
end

def show(rel)
  sql, binds, preparable, retry_ = rel.with_connection { |c| c.to_sql_and_binds(rel.arel) }
  puts sql
  puts "  #{binds.map { |b| b.respond_to?(:value_for_database) ? b.value_for_database.inspect : b.inspect }.join(", ")} #{preparable.inspect} #{retry_.inspect}"
  puts "  #{rel.to_sql}" unless rel.eager_loading? # (not on Corundum yet)
rescue => e
  puts "#{e.class}: #{e.message}"
end

show Post.all
show Post.order(:id)
show Post.order(id: :desc, title: :asc)
show Post.where(id: 3)
show Post.where(id: 3).limit(1)
show Post.where(title: "a", votes: 2).order(:votes)
show Post.where(title: nil)
show Post.where.not(title: nil)
show Post.where.not(votes: 4)
show Post.where(votes: 1..5)
show Post.where(votes: 3..)
show Post.where("votes > ?", 2)
show Post.where("votes > 1")
show Post.where("votes > ? AND id IN (?)", 2, [1, 2])
show Post.where("id IN (?)", [])
show Post.where("title = ? OR title IS NULL", nil)
show Post.where("votes > :v AND title != :t AND votes < :v + 9", v: 2, t: "it's")
show Post.where("title = :t AND votes::text = '1'", t: "x")
show Post.where("title = ?", :sym).where("votes = ?", 1.5).where("1 = ?", true)
show Post.where("title > ? AND title < ?", Time.utc(2026, 1, 2, 3, 4, 5.5), Date.new(2026, 1, 2))
show Post.where("id IN (?)", Post.where(votes: 1).select(:id))
show Post.where(title: "it's ? a \\ test").where("votes = ?", 1)
show Post.where(id: [1, 2, 3])
show Post.where(id: [])
show Post.where(id: 2**70)
show Post.select(:id, :title).distinct
show Post.select("count(*) AS n")
show Post.group(:author_id).having("count(*) > 1").select(:author_id)
show Post.limit(5).offset(10)
show Post.offset(10)
show Post.joins(:author).where(authors: { name: "x" })
show Post.left_joins(:author)
show Post.includes(:author).references(:author)
show Author.joins(:posts).distinct
show Post.where(title: "a").or(Post.where(votes: 1))
show Post.where(Post.arel_table[:votes].gt(3))
show Post.where(Post.arel_table[:votes].lteq(3)).where(Post.arel_table[:title].not_eq("x"))
show Post.lock
show Legacy.where(id: 1)
show Post.from("posts")
show Post.where(author_id: Author.where(name: "x").select(:id))
show Post.where(id: 1).unscope(:where).order(:title).reverse_order
show Author.where(name: "z").limit(1)
a = Author.create!(name: "x")
p a.id, a.new_record?
show a.posts
show a.posts.where(votes: 0)
show Post.where(author: a)
puts Post.where(id: 1).to_sql
puts Post.count, Post.where(votes: 0).count, Post.maximum(:votes).inspect
b = Post.create!(title: "t", votes: 3, author: a)
p b.author_id, b.author.name
p Post.where(votes: 3).pluck(:title), Post.order(:id).first.title, Post.exists?(title: "t"), a.posts.count, a.posts.where(votes: 3).to_a.size

# records built from a query: each its own, callbacks run when a model has them
Post.create!(title: "u", votes: 4)
ps = Post.order(:id).to_a
ps[0].title = "changed"
p ps.map(&:title), ps.map(&:new_record?), ps.map(&:changed?), Post.order(:id).pluck(:title)
class Note < ActiveRecord::Base
  self.table_name = "posts"
  attr_reader :found
  after_find { @found = true }
end
p Note.order(:id).map(&:found), Note.first.title
