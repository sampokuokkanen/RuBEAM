# FriendlyId: slugs, their history, scopes, sequences, reserved words, a locale's own column
require "active_record"
require "friendly_id"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:friendly_id_slugs) do |t|
    t.string :slug, null: false
    t.integer :sluggable_id, null: false
    t.string :sluggable_type, limit: 50
    t.string :scope
    t.datetime :created_at
  end
  create_table(:towns) { |t| t.string :name; t.string :slug; t.string :type; t.integer :size }
  create_table(:streets) { |t| t.references :town; t.string :name; t.string :slug }
  create_table(:posts) { |t| t.string :title; t.string :slug }
  create_table(:pages) { |t| t.string :title; t.string :slug_en; t.string :slug_fi }
  create_table(:people) { |t| t.string :login }
  create_table(:notes) { |t| t.string :title; t.string :path }
end

FriendlyId.defaults do |config|
  config.use :reserved
  config.reserved_words = %w[new edit]
end

class Town < ActiveRecord::Base
  extend FriendlyId
  friendly_id :name, use: [:slugged, :history]
  has_many :streets
  scope :big, -> { where(size: 10..) }
  def should_generate_new_friendly_id? = name_changed? || super
end

class City < Town; end

class Street < ActiveRecord::Base
  extend FriendlyId
  belongs_to :town
  friendly_id :name, use: :scoped, scope: :town
end

class Post < ActiveRecord::Base
  extend FriendlyId
  friendly_id :candidates, use: %i[slugged sequentially_slugged]
  def candidates = [:title]
end

class Page < ActiveRecord::Base
  extend FriendlyId
  friendly_id :title, use: [:slugged, :simple_i18n]
end

class Person < ActiveRecord::Base
  extend FriendlyId
  friendly_id :login
end

class Note < ActiveRecord::Base
  extend FriendlyId
  friendly_id :title do |config|
    config.use :slugged
    config.slug_column = "path"
    config.slug_limit = 8
    config.sequence_separator = "_"
  end
end

I18n.available_locales = %i[en fi]
town = Town.create!(name: "New York", size: 20)
p town.slug, town.to_param, town.friendly_id
p Town.friendly.find("new-york").id, Town.friendly.find(town.id).id, Town.friendly.find(town.id.to_s).id
p Town.friendly.exists?("new-york"), Town.friendly.exists?("york"), Town.exists?(town.id)
p Town.big.friendly.find("new-york").name, Town.where(size: 1).friendly.exists?("new-york")
begin
  Town.friendly.find("nowhere")
rescue ActiveRecord::RecordNotFound => e
  p e.message, e.model, e.primary_key, e.id
end
p Town.friendly.find("nowhere", allow_nil: true)
begin
  Town.find("nowhere")
rescue ActiveRecord::RecordNotFound => e
  p e.message
end

town.update!(name: "Old York")
p town.slug, town.slugs.map(&:slug), Town.friendly.find("new-york").slug, Town.friendly.exists?("new-york")
p FriendlyId::Slug.order(:id).map { |s| [s.slug, s.sluggable_type, s.sluggable.name, s.to_param] }
again = Town.create!(name: "Old York", size: 1)
p again.slug.match?(/\Aold-york-\h{8}-/), again.slugs.count
city = City.create!(name: "Espoo", size: 12)
p city.slug, City.friendly.find("espoo").class, City.friendly_id_config.base, City.friendly.exists?("old-york")
bad = Town.new(name: "edit", size: 1)
p bad.valid?, bad.errors.full_messages, bad.slug
town.destroy
p FriendlyId::Slug.where(sluggable_id: town.id).count

other = Town.create!(name: "Rome", size: 3)
a = other.streets.create!(name: "Main")
b = again.streets.create!(name: "Main")
c = again.streets.create!(name: "Main")
p a.slug, b.slug, c.slug == "main", other.streets.friendly.find("main").id == a.id
p Post.create!(title: "Hello there").slug, Post.create!(title: "Hello there").slug, Post.create!(title: "Hello there").slug
page = Page.create!(title: "Good day")
I18n.with_locale(:fi) { page.set_friendly_id("Hyvää päivää"); page.save!; p page.to_param, Page.friendly.find("hyvaa-paivaa").id }
p page.slug_en, page.slug_fi, page.to_param
person = Person.create!(login: "ada")
p person.to_param, Person.friendly.find("ada").id, Person.friendly_id_config.uses?(:slugged)
n = Note.create!(title: "A long title")
p n.path, n.to_param, Note.friendly.find(n.path).id, Note.create!(title: "A long title").path.size
p Town.friendly_id_config.uses?(:history), Town.friendly_id_config.uses?(FriendlyId::Slugged), Town.new.friendly_id_config.query_field
p "abc".friendly_id?, 5.friendly_id?, "5".friendly_id?, nil.unfriendly_id?, town.unfriendly_id?
p Town.new(name: "x", size: 1).dup.slug, other.dup.slug
Thread.new { p Town.friendly_id_config.query_field, Note.friendly_id_config.slug_limit }.join
class Tag < ActiveRecord::Base
  self.table_name = "posts"
  include FriendlyId
  friendly_id :title, use: "slugged"
end
p Tag.create!(title: "By a name").slug
