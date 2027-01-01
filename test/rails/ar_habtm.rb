# has_and_belongs_to_many: the join table without a model of one's own
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:recipes) { |t| t.string :title }
  create_table(:labels) { |t| t.string :word }
  create_table(:people) { |t| t.string :name }
  create_join_table(:recipes, :labels)
  create_table(:cooks_dishes, id: false) { |t| t.integer :dish_id; t.integer :cook_id }
  create_table(:books) { |t| t.string :title }
  create_table(:films) { |t| t.string :title }
  create_table(:notes) { |t| t.references :about, polymorphic: true; t.string :text }
  create_table(:book_fans, id: false) { |t| t.references :book; t.references :person }
  create_table(:film_fans, id: false) { |t| t.references :film; t.references :person }
end

class Recipe < ActiveRecord::Base
  has_and_belongs_to_many :labels, after_add: :noted, after_remove: ->(r, l) { r.log << "without #{l.word}" } do
    def words = map(&:word).sort
  end
  has_and_belongs_to_many :cooks, -> { order(:name) }, class_name: "Person", join_table: "cooks_dishes",
    foreign_key: :dish_id, association_foreign_key: :cook_id
  def log = (@log ||= [])
  def noted(label) = log << "with #{label.word}"
end

class Label < ActiveRecord::Base
  has_and_belongs_to_many :recipes
end

class Person < ActiveRecord::Base
  has_and_belongs_to_many :dishes, class_name: "Recipe", join_table: "cooks_dishes", foreign_key: :cook_id, association_foreign_key: :dish_id
end

# In a concern, whose methods the callbacks call
module Rated
  extend ActiveSupport::Concern
  included do
    has_and_belongs_to_many :fans, class_name: "Person", join_table: "#{table_name.singularize}_fans", after_add: :count_fan, before_remove: :lose_fan do
      def names = map(&:name)
    end
    has_many :notes, as: :about, after_add: ->(o, n) { puts "note #{n.text} on #{o.class}" }
  end
  def count_fan(person) = puts("#{person.name} likes #{self.class}")
  def lose_fan(person) = puts("#{person.name} no more")
end

class Note < ActiveRecord::Base
  belongs_to :about, polymorphic: true
end

class Book < ActiveRecord::Base
  include Rated
end

class Film < ActiveRecord::Base
  include Rated
end

class Soup < Recipe
  self.table_name = "recipes"
end

ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| puts "  #{payload[:name]}: #{payload[:sql]}" unless payload[:name] == "SCHEMA" }

quick, green, warm = %w[quick green warm].map { |w| Label.create!(word: w) }
ann, bob = %w[Ann Bob].map { |n| Person.create!(name: n) }
pie = Recipe.create!(title: "Pie", labels: [quick, warm])
puts "-- end of create"
pie.labels << green
pie.labels.delete(quick)
p pie.log, pie.labels.words, pie.label_ids
puts "-- end of add and remove"
tea = green.recipes.create!(title: "Tea")
p Label.find(green.id).recipes.map(&:title), tea.labels.reload.words
tea.cooks = [bob, ann]
p Recipe.find(tea.id).cooks.map(&:name), ann.dishes.pluck(:title)
p Recipe.includes(:labels, :cooks).order(:id).map { |r| [r.title, r.labels.words, r.cooks.map(&:name)] }
puts "-- end of includes"
p Recipe.joins(:labels).where(labels: { word: "warm" }).pluck(:title)
p Recipe.eager_load(:cooks).where(people: { name: "Ann" }).map(&:title), Label.where.missing(:recipes).pluck(:word)
puts "-- end of joins"
tea.label_ids = [quick.id, warm.id]
p tea.labels.words, tea.labels.include?(quick), tea.labels.where(word: "warm").count, tea.labels.exists?(green.id)
tea.destroy!
puts "-- end of destroy"
p Recipe.count, Recipe.connection.select_value("SELECT COUNT(*) FROM cooks_dishes"), Recipe.connection.select_value("SELECT COUNT(*) FROM labels_recipes")
r = Recipe.reflect_on_association(:labels)
p r.macro, r.class.name, r.join_table, r.foreign_key, r.association_foreign_key, r.klass
p Recipe.reflect_on_all_associations.map { |a| [a.macro, a.name] }, Recipe.reflect_on_association(:cooks).join_table
p Soup.reflect_on_association(:labels).name, Soup.create!(title: "Leek", labels: [green]).labels.words
pie.labels.clear
p pie.labels.size, Recipe.find(pie.id).labels.to_a
book, film = Book.create!(title: "B"), Film.create!(title: "F")
book.fans << ann << bob
film.fans = [bob]
book.fans.delete(ann)
p book.reload.fans.names, film.reload.fans.names, Book.joins(:fans).count
film.notes.create!(text: "ok")
p film.notes.map(&:text)
book.destroy!
p Film.connection.select_value("SELECT COUNT(*) FROM book_fans"), Film.connection.select_value("SELECT COUNT(*) FROM film_fans")
