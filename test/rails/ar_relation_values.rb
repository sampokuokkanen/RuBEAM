# Each of a relation's values: what it is before anything sets it, what a setter
# leaves (in that relation only), and that a loaded relation refuses.
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:posts) { |t| t.string :title } }
class Post < ActiveRecord::Base; end
Post.create!(title: "a")
Post.create!(title: "b")


R = ActiveRecord::Relation
names = R::MULTI_VALUE_METHODS.map { |n| "#{n}_values" } + R::SINGLE_VALUE_METHODS.map { |n| "#{n}_value" }
names.each do |m|
  rel = Post.all
  before = rel.public_send(m)
  rel.public_send("#{m}=", [:x])
  puts "#{m}: #{before.inspect} #{rel.public_send(m).inspect} #{Post.all.public_send(m).inspect}"
end

puts Post.all.where_clause.empty?, Post.where(id: 1).where_clause.empty?
puts Post.all.having_clause.empty?, Post.group(:id).having("id > 1").having_clause.empty?
puts Post.all.from_clause.empty?, Post.from("posts").from_clause.empty?

loaded = Post.order(:id).load
begin
  loaded.limit_value = 1
rescue => e
  puts e.class
end

r = Post.where(title: "a")
s = r.limit(1).order(id: :desc)
p r.limit_value, s.limit_value, r.order_values.size, s.order_values.size
p Post.order(:id).last.title, Post.order(:id).reverse_order.first.title, Post.last(2).map(&:title)
p Post.order(:id).unscope(:order).order_values, Post.limit(1).except(:limit).limit_value
puts Post.where(id: 1).merge(Post.where(title: "a").limit(3)).to_sql
