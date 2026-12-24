# Records loaded from a query, in every shape a result can have: built from
# the class's template in one native call when the load has no block, no
# inheritance column and no callbacks (Corundum: _load_from_sql), by Rails
# otherwise; each one its own.
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:posts) { |t| t.string :title; t.integer :votes; t.float :score; t.boolean :hidden }
  create_table(:animals) { |t| t.string :type; t.string :name }
end
class Post < ActiveRecord::Base; end
class Found < ActiveRecord::Base
  self.table_name = "posts"
  after_find { @seen = true }
  def seen? = @seen
end
class Strict < ActiveRecord::Base
  self.table_name = "posts"
  self.strict_loading_by_default = true
end
class Animal < ActiveRecord::Base; end
class Dog < Animal; end
class Cat < Animal; end

3.times { |i| Post.create!(title: "t#{i}", votes: i * 2, score: i / 2.0, hidden: i.odd?) }
Dog.create!(name: "rex")
Cat.create!(name: "tom")

posts = Post.order(:id).to_a
p posts.map { |x| [x.id, x.title, x.votes, x.score, x.hidden] }
p posts.map(&:persisted?), posts.map(&:new_record?), posts.map(&:changed?)
posts[0].title = "changed"
p posts.map(&:title), posts.map(&:changed?)
p Post.order(:id).map(&:title)
posts[1].update!(votes: 99)
p Post.order(:id).map(&:votes)

# columns in another order, some missing, some the model doesn't have
p Post.select(:votes, :id).order(:id).map { |x| [x.id, x.votes, x.has_attribute?(:title)] }
p Post.select("title, votes * 10 AS tens, id").order(:id).map { |x| [x.id, x.title, x.tens] }
p Post.select("count(*) AS n").to_a.map(&:n)
x = Post.select(:id).first
begin
  x.title
rescue ActiveModel::MissingAttributeError => e
  puts "missing: #{e.message}"
end

p Post.where(votes: 0).to_a.size, Post.where(votes: -1).to_a
p Post.find_by_sql("SELECT * FROM posts WHERE id = 3").map(&:title)
p Post.order(:id).limit(1).map(&:attributes)

p Found.order(:id).map(&:seen?)
p Strict.order(:id).map(&:strict_loading?), Post.order(:id).map(&:strict_loading?)
p Animal.order(:id).map { |a| [a.class, a.name] }
p Dog.all.map(&:name)
p Post.order(:id).each_with_index.map { |r, i| [i, r.title] }
p(Post.order(:id).to_a.tap { |rs| rs.each { |r| r.votes += 1 } }.map(&:votes))
p Post.order(:id).map(&:votes)
loaded = []
Post.order(:id).find_each(batch_size: 2) { |r| loaded << r.id }
p loaded
p Post.order(:id).pluck(:title)
