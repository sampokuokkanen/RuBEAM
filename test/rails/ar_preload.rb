# includes and preload, by kind of association, with the queries they make;
# and scopes on associations, and relations merged in place
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:users) { |t| t.string :n }
  create_table(:posts) { |t| t.integer :user_id; t.string :t }
  create_table(:comments) { |t| t.integer :post_id; t.integer :user_id; t.string :b }
  create_table(:notes) { |t| t.references :record, polymorphic: true; t.string :b }
end
class User < ActiveRecord::Base
  has_many :posts
  has_many :comments, through: :posts
  has_one :note, as: :record
  has_one :last_post, -> { order(id: :desc) }, class_name: "Post"
end
class Post < ActiveRecord::Base
  belongs_to :user
  has_many :comments
  has_many :commenters, through: :comments, source: :user
  has_many :notes, as: :record
end
class Comment < ActiveRecord::Base
  belongs_to :post
  belongs_to :user
end
class Note < ActiveRecord::Base
  belongs_to :record, polymorphic: true
end
us = %w[ann bob cy].map { |n| User.create!(n: n) }
us.first(2).each_with_index { |u, i| (i + 1).times { |k| q = u.posts.create!(t: "#{u.n}#{k}"); us.each { |c| q.comments.create!(user: c, b: "#{c.n} on #{q.t}") }; q.notes.create!(b: "note #{q.t}") } }
us.each { |u| Note.create!(record: u, b: "n #{u.n}") }
ActiveSupport::Notifications.subscribe("sql.active_record") { |*args| pl = args.last; puts "  SQL #{pl[:sql]}" if pl[:sql].start_with?("SELECT") && pl[:name] != "SCHEMA" }
puts "belongs_to"
p Post.includes(:user).order(:id).map { |x| x.user.n }
puts "has_many"
p User.includes(:posts).order(:id).map { |x| x.posts.map(&:t) }
puts "nested"
p User.includes(posts: { comments: :user }).order(:id).map { |x| x.posts.map { |q| q.comments.map { |c| c.user.n } } }
puts "has_one as"
p User.includes(:note).order(:id).map { |x| x.note&.b }
puts "polymorphic"
p Note.includes(:record).order(:id).map { |x| x.record.class.name }
puts "through"
p User.includes(:comments).order(:id).map { |x| x.comments.map(&:b).size }
p Post.includes(:commenters).order(:id).map { |x| x.commenters.map(&:n) }
puts "two"
p Post.includes(:user, :notes).order(:id).map { |x| [x.user.n, x.notes.map(&:b)] }
puts "preload on records"
ps = Post.order(:id).to_a
ActiveRecord::Associations::Preloader.new(records: ps, associations: [:user]).call
p ps.map { |x| x.user.n }
puts "missing"
p User.includes(:last_post).order(:id).map { |x| x.last_post&.t }
u = User.includes(:last_post).order(:id).last
p u.last_post, u.last_post.present?, u.association(:last_post).loaded?
Note.where(record_type: "User").order(:id).first.destroy
p User.includes(:note).order(:id).map { |x| [x.note.present?, x.note.nil?] }
puts "scopes"
p User.first.last_post.t, User.second.last_post.t
r = User.all
r.merge!(User.where(n: "bob"))
p r.to_sql, [User.order(id: :desc)].inject(User.all, &:merge!).to_sql
