# Eager loading through a join: eager_load, and includes with a condition on the joined table
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:authors) { |t| t.string :name; t.integer :mentor_id }
  create_table(:profiles) { |t| t.string :bio; t.integer :author_id }
  create_table(:posts) { |t| t.string :title; t.integer :author_id; t.integer :votes, default: 0 }
  create_table(:comments) { |t| t.string :body; t.integer :post_id; t.integer :author_id }
  create_table(:tags) { |t| t.string :name }
  create_table(:taggings) { |t| t.integer :post_id; t.integer :tag_id }
end

class Author < ActiveRecord::Base
  belongs_to :mentor, class_name: "Author", optional: true
  has_many :students, class_name: "Author", foreign_key: :mentor_id
  has_one :profile
  has_many :posts, -> { order(:id) }
  has_many :comments, through: :posts
  has_many :hits, -> { where(votes: 5..) }, class_name: "Post"
  has_many :praised, -> { joins(:comments).where(comments: { body: "c1" }) }, class_name: "Post"
  has_many :fives, -> { where("votes = 5") }, class_name: "Post"
  has_many :hit_comments, through: :hits, source: :comments
end

class Profile < ActiveRecord::Base
  belongs_to :author
end

class Post < ActiveRecord::Base
  belongs_to :author, optional: true
  has_many :comments
  has_many :taggings
  has_many :tags, through: :taggings
  after_find { @found = true }
  attr_reader :found
end

class Comment < ActiveRecord::Base
  belongs_to :post
  belongs_to :author, optional: true
end

class Tag < ActiveRecord::Base
  has_many :taggings
end

class Tagging < ActiveRecord::Base
  belongs_to :post
  belongs_to :tag
end

ann = Author.create!(name: "ann")
bo = Author.create!(name: "bo", mentor: ann)
cy = Author.create!(name: "cy", mentor: ann)
Profile.create!(author: ann, bio: "first")
p1 = Post.create!(title: "one", author: ann, votes: 9)
p2 = Post.create!(title: "two", author: ann)
p3 = Post.create!(title: "three", author: bo, votes: 5)
Post.create!(title: "nobody's")
Comment.create!(post: p1, author: bo, body: "c1")
Comment.create!(post: p1, author: cy, body: "c2")
Comment.create!(post: p3, author: bo, body: "c3")
red, blue = Tag.create!(name: "red"), Tag.create!(name: "blue")
[[p1, red], [p1, blue], [p2, red], [p3, blue]].each { |post, tag| Tagging.create!(post: post, tag: tag) }

ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| puts "  SQL #{payload[:sql]}" unless payload[:name] == "SCHEMA" }

def look(title, rel)
  puts title
  yield rel.to_a
end

look("belongs_to", Post.eager_load(:author).order(:id)) { |ps| p ps.map { |x| [x.title, x.author&.name, x.found] } }
look("references", Post.includes(:author).references(:author).order(:id)) { |ps| p ps.map { |x| x.author&.name } }
look("condition", Post.includes(:author).where(authors: { name: "ann" }).order(:id)) { |ps| p ps.map { |x| x.author.name } }
look("has_many", Author.eager_load(:posts).order(:id)) { |as| p as.map { |a| [a.name, a.posts.map(&:title), a.posts.loaded?, a.posts.size] } }
look("inverse", Author.eager_load(:posts).order(:id)) { |as| p as.map { |a| a.posts.map { |x| x.author.name } } }
look("nested", Author.eager_load(posts: { comments: :author }).order(:id)) do |as|
  p as.map { |a| [a.name, a.posts.map { |x| [x.title, x.comments.map { |c| [c.body, c.author.name] }] }] }
end
look("two at once", Post.eager_load(:comments, :tags).order(:id)) { |ps| p ps.map { |x| [x.title, x.comments.map(&:body), x.tags.map(&:name)] } }
look("has_one", Author.eager_load(:profile).order(:id)) { |as| p as.map { |a| [a.name, a.profile&.bio, a.association(:profile).loaded?] } }
look("through", Author.eager_load(:comments).order(:id)) { |as| p as.map { |a| [a.name, a.comments.map(&:body)] } }
look("self join", Author.eager_load(:mentor, :students).order(:id)) { |as| p as.map { |a| [a.name, a.mentor&.name, a.students.map(&:name)] } }
look("scoped", Author.eager_load(:hits).order(:id)) { |as| p as.map { |a| [a.name, a.hits.map(&:title)] } }
look("shared child", Post.eager_load(author: :students).order(:id)) { |ps| p ps.map { |x| [x.title, x.author&.students&.map(&:name)] } }
look("part of the children", Author.eager_load(:posts).where("posts.votes > 4").order(:id)) { |as| p as.map { |a| [a.name, a.posts.map(&:title)] } }
look("limit", Author.eager_load(:posts).order(:id).limit(1)) { |as| p as.map { |a| a.posts.size } }
look("strict", Author.eager_load(:posts).strict_loading.where(name: "ann")) do |as|
  p as.first.posts.map(&:title)
  as.first.posts.first.comments.to_a
rescue ActiveRecord::StrictLoadingViolationError => e
  puts e.class
end
look("with a preload", Post.eager_load(:author).preload(:tags).order(:id)) { |ps| p ps.map { |x| [x.author&.name, x.tags.map(&:name)] } }

puts "joins"
%i[hits fives praised hit_comments].each { |a| p a, Author.joins(a).order(:id).pluck(:name), Author.left_joins(a).order(:id).ids }
look("scope with a join", Author.eager_load(:praised).order(:id)) { |as| p as.map { |a| a.praised.map(&:title) } }
look("and the same table", Author.eager_load(:praised, posts: :comments).order(:id)) { |as| p as.map { |a| [a.praised.map(&:title), a.posts.map { |x| x.comments.size }] } }
look("merged trees", Author.eager_load({ posts: :comments }, { posts: [:tags] }).where(id: 1)) { |as| p as.first.posts.map { |x| [x.comments.size, x.tags.size] } }

puts "calculations"
r = Post.includes(:author).references(:author)
p r.count, r.exists?, r.pluck(:title), r.where(authors: { name: "bo" }).first.title, r.find(p1.id).author.name
p Author.eager_load(:posts).count, Author.eager_load(:posts).where(posts: { votes: 9 }).ids
puts r.to_sql, Author.eager_load(posts: :comments).to_sql
p Author.joins(:posts).eager_load(:posts).where(name: "ann").map { |a| a.posts.size }
begin
  Post.eager_load(:nothing).to_a
rescue ActiveRecord::ConfigurationError => e
  puts e.message
end
