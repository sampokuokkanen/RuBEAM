# Queries written out in the program: RuBEAM keeps their statements
# (RuBEAM.KeptQueries). Each chain runs several times, with the values and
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
  alias_attribute :heading, :title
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

# last and pluck
module Marks
  def self.dump(s) = s
  def self.load(s) = s && "<#{s}>"
end

class Grade < ActiveRecord::Base
  self.table_name = "posts"
  self.inheritance_column = nil
  self.implicit_order_column = "votes"
  enum :votes, { none: 0, one: 1, two: 2, three: 3, four: 4, five: 5 }, prefix: true
  attribute :title, :string
  serialize :title, coder: Marks
  scope :by_text, -> { order("votes, id desc") }
  scope :by_function, -> { order(Arel.sql("coalesce(votes, id)")) }
end

2.times do |i|
  one("last") { [Post.last.id, Post.last.title] }
  one("order last") { Post.order(:votes).last }
  one("order desc last") { Post.order(live: :desc, votes: :asc).last }
  one("where last") { Post.where(title: "t#{i}").last }
  one("no last") { Post.where(title: "none").last }
  one("nil last") { Post.where(title: nil).last }
  one("too big last") { Post.where(votes: 2**70).last }
  one("no column last") { Post.where(nope: 1).last }
  one("scope last") { [Post.lively.last.id, Post.odd.last.id, Post.over.last&.id, Post.dead.last.id] }
  one("scope with a limit last") { Post.order(:id).two.last }
  one("subclass last") { [Special.last.id, Special.where(live: true).last.id] }
  one("default scope last") { Popular.last }
  one("own where last") { Tenant.where(live: true).last&.id }
  one("implicit order last") { [Grade.last.id, Grade.where(live: true).last.id] }
  one("text order last") { Grade.by_text.last.id }
  one("text order that can't be reversed") { Grade.by_function.last }

  one("pluck") { Post.pluck(:title) }
  one("order pluck") { Post.order(:id).pluck(:id, :title, :live) }
  one("where pluck") { Post.where(title: "t#{i}").order(votes: :desc).pluck(:votes) }
  one("limit pluck") { Post.order(:id).limit(2).pluck(:id) }
  one("the same column twice") { Post.order(:id).limit(1).pluck(:id, :id) }
  one("no rows") { [Post.where(title: "none").pluck(:id), Post.where(title: "none").pluck(:id, :title)] }
  one("nil pluck") { Post.where(title: nil).pluck(:id) }
  one("too big pluck") { Post.where(votes: 2**70).pluck(:id) }
  one("alias") { Post.where(id: 1).pluck(:heading) }
  one("alias in where") { Post.where(heading: "t1").order(:id).pluck(:id) }
  one("scope pluck") { [Post.lively.pluck(:id), Post.two.pluck(:id)] }
  one("subclass pluck") { Special.order(:id).pluck(:type) }
  one("default scope pluck") { Popular.order(:id).pluck(:votes) }
  one("own where pluck") { Tenant.where(live: true).pluck(:id) }
  one("cast by the model") { [Grade.order(:id).pluck(:votes), Grade.where(id: 1).pluck(:title, :votes, :live)] }
end
Post.where(live: false).scoping { one("scoping, last and pluck") { [Post.last.id, Post.order(:id).pluck(:id)] } }
ActiveRecord::Base.cache { 2.times { one("query cache") { [Post.order(:id).last.id, Post.where(id: 2).pluck(:title)] } } }
one("a plucked array is its own") { a = Post.where(id: 1).pluck(:title); a << 1; [a, Post.where(id: 1).pluck(:title)] }
p [3, 4].first, [[5, 6]].count
module Tally
  def self.where(x) = [x, x]
end
p Tally.where(a: 1).first, Tally.where(a: 1).count, Tally.where(a: 1).last, Tally.where(a: 1).pluck(:a)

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


class Coded < ActiveRecord::Base
  self.table_name = "posts"
  self.inheritance_column = nil
  enum :votes, { none: 0, one: 1 }, prefix: true
  normalizes :title, with: ->(t) { t.strip.presence }
end

# a value that is nil to the database is asked for as IS NULL
Coded.create!(title: "  ", votes: nil, author_id: 77)
%w[none bogus one].each { |v| p Coded.where(author_id: 77, votes: v).count, Coded.where(votes: v, author_id: 77).exists? }
["", " t1 ", "  "].each { |t| p Coded.where(title: t).count, Coded.where(title: t, author_id: 77).pluck(:author_id) }
