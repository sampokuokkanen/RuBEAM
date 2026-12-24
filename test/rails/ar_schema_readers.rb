# Attribute readers compiled from a schema cache (Corundum.SchemaReaders):
# test/rails/run.sh compiles this with CORUNDUM_SCHEMA_CACHE set to
# ar_schema_readers.schema_cache.yml, which Rails loads too. DUMP=1 (CRuby)
# writes it anew.
require "active_record"

CACHE = File.join(__dir__, "ar_schema_readers.schema_cache.yml")
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:", schema_cache_path: CACHE)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:posts) { |t| t.string :title; t.integer :votes; t.datetime :published_at; t.text :body }
  create_table(:animals) { |t| t.string :type; t.string :name }
  create_table(:people) { |t| t.string :name; t.string :email }
  create_table(:legacy_items) { |t| t.string :label }
end
if ENV["DUMP"]
  require "fileutils"
  ActiveRecord::Base.connection_pool.schema_cache.dump_to(CACHE)
  exit
end

module Shouting
  def body = super&.upcase
end

class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true
end

class Post < ApplicationRecord
  include Shouting
  alias_attribute :headline, :title
  def votes = super.to_i * 10
end

class Animal < ApplicationRecord; end
class Dog < Animal
  def name = "dog #{super}"
end
class Person < ApplicationRecord; end
class Item < ApplicationRecord
  self.table_name = "legacy_items"
end

Post.create!(title: "a", votes: 2, published_at: Time.utc(2024, 1, 2), body: "quiet")
Post.create!(title: "b")
Dog.create!(name: "rex")
Animal.create!(name: "cat")
Person.create!(name: "ann", email: "ann@example.com")
Item.create!(label: "old")

post = Post.order(:id).first
p [post.title, post.votes, post.published_at, post.id, post.body, post.headline]
p Post.order(:id).map(&:title), Post.order(:id).map(&:votes)
p Post.select(:id).first.then { |x| begin; x.title; rescue ActiveModel::MissingAttributeError => e; e.message; end }
p Post.select(:id, :title).first.title
post.title = "changed"
p [post.title, post.headline, post.title_was, post.changed]
post.save!
p Post.find(post.id).title
p Post.new.title, Post.new(title: "n").title, Post.new(votes: "7").votes
p [Dog.first.name, Animal.order(:id).map(&:name), Animal.order(:id).map(&:class)]
p [Person.first.name, Person.first.email, Item.first.label]
p post.respond_to?(:title), post.public_send(:title), post[:title], post.read_attribute(:votes)
p Post.pluck(:title), Post.where(title: "b").first.title
Post.reset_column_information
p Post.order(:id).first.title

# an ignored column has no reader, whether the source says which or computes it
class Slim < ApplicationRecord
  self.table_name = "posts"
  self.ignored_columns = %w[body]
end
class Slimmer < ApplicationRecord
  self.table_name = "posts"
  self.ignored_columns += [:body, :votes]
end
[Slim, Slimmer].each { |c| p [c.first.title, c.first.respond_to?(:body), c.first.attributes.keys] }

# a method defined at run time replaces the reader, before or after its first read
class Late < ApplicationRecord
  self.table_name = "posts"
end
p Late.first.title
Late.define_method(:title) { "defined #{self[:title]}" }
p Late.first.title, Late.new.title, Late.first.votes
class Early < ApplicationRecord
  self.table_name = "posts"
end
Early.define_method(:title) { "early" }
p Early.first.title, Early.first.votes
