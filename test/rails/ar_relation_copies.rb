# A relation and what's made from it stay apart: before it's read, after it, and with everything reading keeps
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:notes) { |t| t.string :title; t.integer :stars; t.boolean :hidden, default: false }
end
class Note < ActiveRecord::Base
  scope :good, -> { where("stars > 2") }
  def self.loud = all.map { |n| n.title.upcase }
end
module Two
  def two = limit(2).to_a.size
end
class Shown < ActiveRecord::Base
  self.table_name = "notes"
  default_scope { where(hidden: false) }
end
class Own < ActiveRecord::Base
  self.table_name = "notes"
  def self.default_scope = where(stars: 1..2)
end
class Late < ActiveRecord::Base
  self.table_name = "notes"
end
5.times { |i| Note.create!(title: "n#{i}", stars: i, hidden: i == 4) }
base = Note.order(:id)
first = base.limit(2)
p base.to_a.size, first.to_a.size, base.limit_value, first.limit_value
p base.loaded?, base.limit(1).loaded?, base.where(stars: 3).to_a.map(&:title), base.size
Note.create!(title: "new", stars: 9)
p base.size, base.spawn.size, base.all.size, base.clone.size, base.reload.size
p base.to_sql == base.limit(1).to_sql, base.spawn.to_sql == base.to_sql
none = Note.none
p none.limit(3).to_a, none.where(stars: 1).count, none.or(Note.where(stars: 1)).count
p base.good.pluck(:title), base.good.loud, Note.good.order(stars: :desc).first.title
p Note.where(stars: 1).scoping { [Note.count, Note.limit(5).count, Note.order(:id).to_a.size, Note.unscoped.count] }
p Shown.count, Shown.limit(9).count, Shown.order(:id).last.title, Shown.unscoped.count, Shown.new.hidden
p Own.count, Own.limit(1).to_a.map(&:stars), Own.unscoped.count
p Late.count
Late.class_eval { default_scope { where(stars: 9) } }
p Late.count, Late.limit(5).pluck(:title)
a = Note.where(stars: 1)
b = a.where(title: "n1").or(a.where(stars: 2))
p a.count, b.to_sql, a.merge(Note.where(stars: 2)).to_a.size, a.to_a.size
c = Note.limit(1)
c.limit!(2)
p c.to_a.size
begin
  c.limit!(3)
rescue => e
  p e.class
end
p c.limit(3).to_a.size, Note.extending(Two).order(:id).two
# a model's new relation follows its settings
p Late.unscoped.to_sql
Late.table_name = "shelves"
p Late.unscoped.to_sql
Late.table_name = "notes"
p Late.unscoped.count
class Animal < ActiveRecord::Base; end
class Cat < Animal; end
ActiveRecord::Schema.define { create_table(:animals) { |t| t.string :name } }
p Animal.unscoped.to_sql, Cat.unscoped.to_sql
ActiveRecord::Schema.define { add_column :animals, :type, :string }
Animal.reset_column_information
Cat.reset_column_information
Cat.create!(name: "Tom")
Animal.create!(name: "Any")
p Animal.unscoped.to_sql, Cat.unscoped.to_sql, Cat.count, Animal.count, Cat.limit(5).to_a.map(&:name)

# a module's own copying
module Marked
  attr_reader :mark
  def initialize_copy(other)
    super
    @mark = "copied"
  end
end
marked = Note.extending(Marked)
p marked.mark, marked.limit(1).mark, marked.limit(1).to_sql
