# A record that two owners load or take: the first is still its owner. And a subclass with its own strict loading
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:blogs) { |t| t.string :name }
  create_table(:authors) { |t| t.string :name }
  create_table(:posts) { |t| t.integer :blog_id; t.integer :author_id; t.string :type; t.string :title }
end

class Blog < ActiveRecord::Base
  has_many :posts
end

class Author < ActiveRecord::Base
  has_many :posts
end

class Post < ActiveRecord::Base
  belongs_to :blog
  belongs_to :author, autosave: true
end

class Strict < Post
  self.strict_loading_by_default = true
end

class EachStrict < Post
  self.strict_loading_mode = :n_plus_one_only
end

blog = Blog.create!(name: "b")
author = Author.create!(name: "old")
Post.create!(title: "p", blog: blog, author: author)
blog.posts.reset

post = author.posts.first
author.name = "new"
blog.posts << post
p post.author.name, post.author.equal?(author), post.blog.equal?(blog)
post.title = "q"
post.save!
p Author.find(author.id).name

taken = author.posts.reload.to_a
author.name = "newer"
blog.posts = taken
p taken.first.author.name, taken.first.blog.equal?(blog)

built = author.posts.build(title: "built")
Blog.create!(name: "c").posts << built
p built.author.equal?(author), built.blog.name, built.reload.author.name

author.reload
Strict.create!(title: "s", blog: blog, author: author)
EachStrict.create!(title: "e", blog: blog, author: author)
p author.posts.order(:id).map { |x| [x.strict_loading?, x.strict_loading_mode] }
p author.reload.posts.to_a.map { |x| [x.strict_loading?, x.strict_loading_mode] }
p author.posts.find_by(title: "s").blog.name
