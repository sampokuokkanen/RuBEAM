# Queries written out in the program: Corundum keeps their statements
# (Corundum.KeptQueries). Each chain runs several times, with the values and
# models that must not be answered from a kept statement among them.
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :authors, force: true do |t|
    t.string :name
  end
  create_table :posts, force: true do |t|
    t.string :title
    t.string :type
    t.integer :votes, default: 0
    t.boolean :live, default: true
    t.integer :author_id
  end
end

class Author < ActiveRecord::Base; end

class Post < ActiveRecord::Base
  belongs_to :author, optional: true
  scope :lively, -> { where(live: true).order(votes: :desc) }
  scope :odd, -> { where.not(title: ["t0", "t2"]).where("votes < 9") }
  scope :untitled, -> { where(title: nil) }
  scope :over, -> { where("votes > ?", Floor.votes) }
  scope :two, -> { limit(2) }
end

class Special < Post; end

class Post
  scope :dead, -> { where(live: false) }
end

class Popular < ActiveRecord::Base
  self.table_name = "posts"
  self.inheritance_column = nil
  default_scope { where("votes > 3") }
end

class Floor
  class << self
    attr_accessor :votes
  end
end

class Tenant < ActiveRecord::Base
  self.table_name = "posts"
  self.inheritance_column = nil
  def self.where(*args) = super.rewhere(votes: Floor.votes)
end

# not a model
class Shelf
  def self.order(by) = [by, :shelf].each
end

ann = Author.create!(name: "ann")
6.times { |i| (i.odd? ? Special : Post).create!(title: "t#{i % 3}", votes: i, live: i < 4, author: i == 2 ? ann : nil) }

# (schema lookups left out, see ar_events.rb)
ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _start, _finish, _id, payload|
  next if payload[:name] == "SCHEMA"
  binds = payload[:type_casted_binds]
  STDOUT.puts "  " + [payload[:name], payload[:sql], binds.respond_to?(:call) ? binds.call : binds, payload[:cached]].inspect
end

def show(label)
  r = yield
  puts "#{label}: #{r.map { |x| x.respond_to?(:id) ? "#{x.class} #{x.id}" : x.inspect }.join(", ")}"
rescue => e
  puts "#{label}: #{e.class}"
end

2.times { show("order") { Post.order(:id).to_a } }
show("order desc") { Post.order(votes: :desc, id: :asc).limit(2).to_a }
[3, 1, "2", 99, nil, [1, 2], 2..3, 2**70, "x", true].each { |v| show("id #{v.inspect}") { Post.where(id: v).to_a } }
["t1", :t2, nil, 5].each { |v| show("title #{v.inspect}") { Post.where(title: v).order(:votes).to_a } }
[true, false, "0"].each { |v| show("live #{v.inspect}") { Post.where(live: v, title: "t0").to_a } }
[ann, nil].each { |v| show("author #{v.class}") { Post.where(author: v).to_a } }
show("two wheres") { Post.where(title: "t1").where(votes: 4).to_a }
show("subclass") { Special.order(:id).to_a }
show("subclass where") { Special.where(title: "t1").to_a }
show("no column") { Post.where(nope: 1).to_a }

# first, exists? and count
def one(label)
  r = yield
  puts "#{label}: #{r.respond_to?(:title) ? "#{r.class} #{r.id}" : r.inspect}"
rescue => e
  puts "#{label}: #{e.class}"
end

2.times do |i|
  one("first") { Post.first }
  one("where first") { Post.where(title: "t#{i}").first }
  one("order first") { Post.where(live: true).order(votes: :desc).first }
  one("no first") { Post.where(title: "none").first }
  one("exists?") { Post.exists? }
  one("where exists?") { Post.where(votes: i * 50).exists? }
  one("order exists?") { Post.where(votes: i).order(:id).exists? }
  one("count") { Post.count }
  one("where count") { Post.where(title: "t#{i}", live: true).order(:id).count }
  one("nil count") { Post.where(title: nil).count }
  one("too big") { [Post.where(votes: 2**70).count, Post.where(votes: 2**70).first, Post.where(votes: 2**70).exists?] }
  one("no column") { Post.where(nope: 1).count }
  one("subclass") { [Special.count, Special.first.id, Special.where(votes: 1).exists?] }
  one("limit") { [Post.order(:id).limit(2).count, Post.limit(1).exists?, Post.limit(1).first.id] }
  Floor.votes = i + 2
  show("scope") { Post.lively.to_a }
  show("scope and where") { Post.where(title: "t1").lively.to_a }
  show("scope with not") { Post.odd.order(:id).to_a }
  show("scope of code") { Post.over.to_a }
  show("scope with a limit") { Post.order(:id).two.to_a }
  one("scope with a limit, ends") { [Post.two.count, Post.two.first.id, Post.two.exists?] }
  one("scope of a class reopened") { [Post.dead.count, Post.dead.order(:id).first.id, Post.where(title: "t1").dead.exists?] }
  one("scope ends") { [Post.lively.count, Post.lively.first.id, Post.odd.exists?, Post.untitled.count] }
  one("default scope ends") { [Popular.count, Popular.first.id, Popular.where(votes: 1).exists?] }
  one("own where") { [Tenant.where(live: true).count, Tenant.where(live: true).exists?] }
end
p [3, 4].first, [[5, 6]].count
module Tally
  def self.where(x) = [x, x]
end
p Tally.where(a: 1).first, Tally.where(a: 1).count

# scopes in force
2.times { show("default scope") { Popular.order(:id).to_a } }
Post.where(live: false).scoping { show("scoping") { Post.order(:id).to_a } }
Special.where(live: false).scoping { show("scoping a subclass") { Post.order(:id).to_a + Special.order(:id).to_a } }
Popular.unscoped { show("unscoped") { Popular.order(:id).to_a } }
show("after scoping") { Post.order(:id).to_a }

# a model's own where
[1, 2].each { |n| Floor.votes = n; show("own where, #{n}") { Tenant.where(live: true).to_a } }

# values are computed once, in order, in the caller
def note(x) = (puts "note #{x}"; x)
2.times { Post.where(id: note(1), title: note("t0")).to_a }

# each result is its own
a = Post.where(id: 1).to_a
a.first.title = "changed"
a << nil
show("again") { Post.where(id: 1).to_a }
p Post.where(id: 1).to_a.first.title

# what was written since, and a column added since
Post.create!(title: "new", votes: 9)
show("after a write") { Post.where(votes: 9).to_a }
ActiveRecord::Schema.define { add_column :posts, :extra, :string, default: "e" }
Post.reset_column_information
p Post.where(id: 1).to_a.first.attributes.keys
show("new column") { Post.where(extra: "e").limit(1).to_a }

p Shelf.order(:id).to_a
