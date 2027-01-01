# A relation's methods from a module: extending
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shelves) { |t| t.string :name }
  create_table(:books) { |t| t.references :shelf; t.string :title; t.integer :pages }
end

module Totals
  def total = sum(:pages)
  def longest = order(pages: :desc).first
  def find(*args)
    args.first == "longest" ? longest : super
  end
end

module Titles
  def titles = order(:id).pluck(:title)
  def total = "#{super} pages"
end

class Shelf < ActiveRecord::Base
  has_many :books
  has_many :counted, -> { where(pages: 1..).extending(Totals) }, class_name: "Book"
end

class Book < ActiveRecord::Base
  belongs_to :shelf
  def self.with_totals = all.extending(Totals)
  scope :counted, -> { extending(Totals) }
  scope :short, -> { where(pages: ..500) }
end

shelf = Shelf.create!(name: "a")
[["Dune", 600], ["Emma", 400], ["Ulysses", 900]].each { |t, n| shelf.books.create!(title: t, pages: n) }
Book.create!(title: "Loose", pages: 10)

all = Book.extending(Totals)
p all.total, all.longest.title, all.find("longest").title, all.find(1).title
p all.where(pages: ..500).total
p all.where(pages: ..500).longest.title
p Book.where(title: "Emma").with_totals.total
p shelf.books.extending(Totals).total, shelf.books.where(pages: 500..).extending(Totals).longest.title

both = Book.where.not(shelf_id: nil).extending(Totals).extending(Titles)
p both.titles, both.total
p Book.extending(Totals, Titles).total
p Book.extending(Titles, Totals).total
p both.extending_values.map(&:name), both.is_a?(Totals), Book.all.is_a?(Totals)
p Book.all.respond_to?(:total), all.respond_to?(:total)
p all.extending(Totals).total, all.merge(Book.where(id: 1)).total
p all.class == Book.all.class, all.to_sql
begin
  Book.all.total
rescue NoMethodError => e
  p e.name
end
begin
  all.find(99)
rescue ActiveRecord::RecordNotFound => e
  p e.message
end
p Book.short.merge(Book.counted).total, Book.counted.short.total, Book.where(id: 1).merge(Book.extending(Titles)).titles
p shelf.counted.total, shelf.counted.where(pages: ..500).total, shelf.counted.size

# what a relation can't be given here raises with advice, and never goes on without the methods
def right_or_refused(advice)
  yield ? "right" : "wrong"
rescue NotImplementedError => e
  e.message.include?(advice) ? "right" : e.message
end
puts right_or_refused("Put them in a module") { all.extending { define_method(:few) { 4 } }.few == 4 }
module Few; def few = 4; end
made = Object.const_get("Fe" + "w")
puts right_or_refused("the compiler didn't see") { all.extending(made).few == 4 }
puts right_or_refused("isn't in the body of class") { Book.has_and_belongs_to_many(:labels); Book.reflect_on_association(:labels) != nil }
