# What a record says has changed, and what `save` writes, however often it was
# asked before; and records made through an association.
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:posts) { |t| t.string :title }
  create_table(:comments) { |t| t.integer :post_id; t.string :body; t.integer :votes, default: 0 }
end
class Post < ActiveRecord::Base
  has_many :comments
  has_one :first_comment, class_name: "Comment"
end
class Comment < ActiveRecord::Base
  belongs_to :post, optional: true
end
def show(what, value) = puts("#{what}: #{value.inspect}")
def row(c) = Comment.where(id: c.id).pluck(:post_id, :body, :votes)

c = Comment.new(body: "x")
show "new", [c.changed, c.changed?]
c.post_id = 5
show "assigned after asking", [c.changed, c.changes, c.post_id_was, c.changed_attribute_names_to_save]
c.save!
show "saved", [c.changed, c.saved_changes, c.previous_changes.keys, row(c)]

c.changed?
c.body = "y"
show "again", [c.changed, c.body_was, c.body_change, c.body_changed?(from: "x", to: "y"), c.has_changes_to_save?]
show "save", [c.save!, c.saved_changes, c.saved_change_to_body?, c.body_before_last_save, row(c)]
c.body = "z"
c.body = "y"
show "set back", [c.changed, c.save!, c.saved_changes]

c.votes += 1
c.changes
c.votes += 1
c.update!(body: "w")
show "update", [c.saved_changes, row(c)]

c.body_will_change!
show "forced", [c.changed, c.changes]
c.votes = 9
show "forced and assigned", [c.changed, c.save!, row(c), c.changed]
c.body = "undo"
c.votes = 10
c.restore_attributes(["body"])
show "restored", [c.body, c.changed]
c.clear_changes_information
show "cleared", [c.changed, c.votes]
c.votes = 3
c.changed
c.reload
show "reloaded", [c.changed, c.votes]
c.changed
d = c.dup
d.body = "dup"
show "dup", [d.changed, c.changed, d.new_record?, d.id, d.save!, d.id == c.id, row(d), row(c), Comment.count]

# through an association
post = Post.create!(title: "p")
a = post.comments.create!(body: "a")
b = post.comments.create(body: "b")
e = post.comments.build(body: "e")
show "build", [e.changed, e.post_id, e.save!]
f = Comment.new(body: "f")
post.comments << f
g = post.comments.where(votes: 7).create!(body: "g")
h = Post.create!(title: "q").comments.create!(body: "h") { |r| r.votes = 4 }
show "rows", [a, b, e, g, h].map { |r| row(r) } + [Comment.where(body: "f").pluck(:post_id)]
show "back", [Comment.find(a.id).post.title, Comment.find(h.id).post.title, Post.find(post.id).comments.order(:id).map(&:body)]
one = post.create_first_comment!(body: "one")
show "has_one", row(one)
show "find_or_create_by", post.comments.find_or_create_by!(body: "foc").then { |r| row(r) }

# without attributes of its own (ActiveModel alone)
class Person
  include ActiveModel::Dirty
  define_attribute_methods :name
  attr_reader :name
  def initialize = @name = "a"
  def name=(v)
    name_will_change! unless v == @name
    @name = v
  end
  def save = changes_applied
end
q = Person.new
show "model", [q.changed?, q.changes]
q.name = "b"
show "model changed", [q.changed, q.changes, q.name_was]
q.save
show "model saved", [q.changed?, q.previous_changes, q.name_previously_was]
q.name = "c"
q.name = "d"
show "model again", [q.changes, q.previous_changes]

# an update writes updated_at too
ActiveRecord::Schema.define { create_table(:notes) { |t| t.string :title; t.timestamps } }
class Note < ActiveRecord::Base; end
Note.create!(title: "a")
Note.update_all(created_at: "2020-01-02 03:04:05", updated_at: "2020-01-02 03:04:05")
n = Note.first
n.update!(title: "b")
show "updated_at", [n.saved_changes.keys, Note.first.updated_at.year > 2020, Note.first.created_at.year]
