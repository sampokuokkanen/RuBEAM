# What an association asks for, for one owner after another: its SQL, what it
# loads, and what the loaded records know of their owner
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:authors) { |t| t.string :name; t.string :code; t.string :type }
  create_table(:posts) { |t| t.integer :author_id; t.string :author_code; t.string :title; t.integer :votes; t.string :type }
  create_table(:profiles) { |t| t.integer :author_id; t.string :bio }
  create_table(:notes) { |t| t.string :about_type; t.integer :about_id; t.string :body }
  create_table(:hidden_things) { |t| t.integer :author_id; t.boolean :live }
end
class Author < ActiveRecord::Base
  has_many :posts, inverse_of: :author
  has_many :coded, class_name: "Post", primary_key: :code, foreign_key: :author_code
  has_many :best, -> { where("votes > 1").order(votes: :desc) }, class_name: "Post"
  has_many :mine, ->(a) { where(title: a.name) }, class_name: "Post"
  has_many :reviews
  has_many :counted, class_name: "Post"
  has_many :notes, as: :about
  has_many :post_notes, through: :posts, source: :notes
  has_many :hidden_things
  has_many :strict, class_name: "Post", strict_loading: true
  has_one :profile
end
class Editor < Author; end
class Post < ActiveRecord::Base
  belongs_to :author, optional: true
  has_many :notes, as: :about
end
class Review < Post; end
class Profile < ActiveRecord::Base
  belongs_to :author
  after_find { (@log ||= []) << "found with #{association(:author).loaded?}" }
  attr_reader :log
end
class Note < ActiveRecord::Base
  belongs_to :about, polymorphic: true
end
class HiddenThing < ActiveRecord::Base
  default_scope { where(live: true) }
end

a, b, e = Author.create!(name: "ann", code: "A"), Author.create!(name: "bob", code: "B"), Editor.create!(name: "eve", code: "E")
[a, b, e].each_with_index do |o, i|
  3.times { |n| (n == 2 ? Review : Post).create!(author: o, author_code: o.code, title: n == 0 ? o.name : "t#{n}", votes: n + i) }
  Profile.create!(author: o, bio: "of #{o.name}")
  Note.create!(about: o, body: "on #{o.name}")
  Note.create!(about: o.posts.first, body: "on #{o.name}'s post")
  HiddenThing.create!(author_id: o.id, live: true)
  HiddenThing.create!(author_id: o.id, live: false)
end

def show(what)
  puts "#{what}: #{yield.inspect}"
rescue => e
  puts "#{what}: #{e.class}"
end
MANY = %i[posts coded best mine reviews counted notes post_notes hidden_things]

2.times do
  Author.order(:id).each do |o|
    puts "-- #{o.name}"
    MANY.each do |n|
      puts "#{n}: #{o.public_send(n).to_sql}"
      puts "  #{o.public_send(n).to_a.map(&:id).inspect} #{o.public_send(n).count} #{o.public_send(n).where_values_hash.inspect}"
      puts "  #{Author.find(o.id).public_send(n).order(id: :desc).limit(2).map(&:id).inspect} #{Author.find(o.id).public_send(n).exists?}"
    end
    p o.profile.bio, o.profile.log, o.profile.author.equal?(o) || o.profile.author == o
    p o.posts.map { |x| [x.class, x.association(:author).loaded?, x.author.name] }

    p o.posts.new(title: "n").attributes.compact, o.notes.build.attributes.compact
    p Post.find(o.posts.first.id).author, Note.find_by(about: o).about
  end
end

# owners that aren't saved, or change
n = Author.new(name: "new", code: "A")
show("new") { [n.posts.to_a, n.posts.to_sql, n.posts.where(votes: 1).to_a, n.coded.map(&:id)] }
n.posts.build(title: "built")
n.save!
show("saved") { [n.posts.map(&:title), n.posts.where(title: "built").count, Author.find(n.id).posts.count] }
o = Author.find(a.id)
o.coded.to_a
o.code = "B"
show("another key") { [o.coded.map(&:id), o.coded.to_sql, o.coded.reload.map(&:id), o.coded.where(votes: 2).map(&:id)] }
o.code = nil
show("no key") { [o.coded.reload.map(&:id), Author.new.coded.to_a] }
show("no key, by itself") { x = Author.create!(name: "x"); [x.coded.to_a, x.coded.to_sql, x.coded.where(votes: 1).to_a] }
o = Author.find(a.id)
show("create") { o.posts.create!(title: "made", votes: 9); [o.posts.size, o.posts.where(votes: 9).pluck(:title), o.posts.last.author_id] }
show("destroy") { o.posts.where(votes: 9).destroy_all; [o.posts.reload.size, o.posts.where(votes: 9).to_a] }
show("ids") { [o.post_ids, o.posts.ids, o.posts.find(o.posts.first.id).id] }
show("not theirs") { o.posts.find(b.posts.first.id) }

# scopes around them
show("scoping") { Post.where(votes: 1).scoping { [o.posts.reload.map(&:id), o.posts.where(title: "t1").to_sql] } }
show("after it") { [o.posts.reload.map(&:id), o.posts.to_sql] }
show("scoping, all queries") { Post.where(votes: 1).scoping(all_queries: true) { [Author.find(a.id).posts.map(&:id), Author.find(a.id).posts.to_sql] } }
show("their scoping") { o.posts.scoping { [Post.count, Post.where(votes: 1).to_sql] } }
show("merge") { Post.where(votes: 1).merge(o.posts).to_sql }
show("or") { o.posts.where(votes: 0).or(o.posts.where(votes: 1)).map(&:id) }
show("join") { Author.joins(:posts).merge(Post.where(votes: 2)).distinct.pluck(:name) }
show("preload") { Author.preload(:posts, :profile).map { |x| [x.posts.loaded?, x.posts.size, x.profile&.bio] } }

# strict loading
show("strict") { a.reload.strict.to_a }
s = Author.find(a.id)
s.strict_loading!
show("strict owner") { s.posts.to_a }
s = Author.find(a.id)
s.strict_loading!(mode: :n_plus_one_only)
show("n + 1") { [s.posts.to_a.size, s.posts.map(&:strict_loading?)] }
show("n + 1, on") { s.posts.first.notes.to_a }
show("not strict") { Author.find(a.id).posts.map { |x| [x.strict_loading?, x.strict_loading_mode] }.uniq }

# an association made after others were used, and one made anew
class Profile
  has_many :notes, as: :about
  belongs_to :author, class_name: "Editor", optional: true
end
show("late") { [Profile.first.notes.to_sql, Profile.last.author, Profile.new(author_id: 1).author] }
show("polymorphic") { [Note.where(about: a).to_sql, Note.where(about: [a, b, Post.first]).to_sql, Note.where(about: Author.where(name: "ann")).map(&:body), Note.where(about: 1).to_sql, Note.where(about: []).to_a, Note.where.not(about: a).count] }
class Letter < Post; end
show("a new subclass") { Letter.create!(author: b, title: "d"); [b.reviews.to_sql, Author.find(b.id).posts.map(&:class)] }
ActiveRecord::Schema.define { add_column :posts, :extra, :string, default: "x" }
Post.reset_column_information
show("a new column") { Author.find(b.id).posts.map(&:extra) }
ActiveRecord::Schema.define { change_column :posts, :author_id, :string }
Post.reset_column_information
show("another type") { [Author.find(b.id).posts.to_sql, Author.find(b.id).posts.where(votes: 1).to_sql, Author.find(b.id).posts.count] }
show("reflection") { r = Author.reflect_on_association(:posts); [r.klass, r.class_name, r.foreign_key, r.inverse_of&.name, r == Author.reflect_on_association(:posts)] }
show("unknown") { a.association(:nope) }
