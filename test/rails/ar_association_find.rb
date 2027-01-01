# `owner.records.find(id)`: the queries, the records and the errors, for each kind of association
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:shelves) { |t| t.string :name; t.string :code }
  create_table(:books) { |t| t.integer :shelf_id; t.string :title; t.string :type; t.boolean :gone, default: false; t.string :shelf_code }
  create_table(:notes) { |t| t.integer :subject_id; t.string :subject_type; t.string :text }
  create_table(:pages) { |t| t.integer :book_id; t.integer :number }
end
class Shelf < ActiveRecord::Base
  has_many :books
  has_many :novels
  has_many :kept, class_name: "Kept", foreign_key: :shelf_id
  has_many :coded, class_name: "Book", primary_key: :code, foreign_key: :shelf_code
  has_many :named, -> { where("title LIKE 'b%'") }, class_name: "Book"
  has_many :inversed, class_name: "Book", inverse_of: :shelf
  has_many :notes, as: :subject
  has_many :pages, through: :books
  has_many :own, class_name: "Book" do
    def find(id) = [:own, id]
  end
end
class Book < ActiveRecord::Base
  belongs_to :shelf
  has_many :pages
  has_many :notes, as: :subject
  def self.find(*) = raise("not through this")
end
class Novel < Book; end
class Kept < ActiveRecord::Base
  self.table_name = "books"
  self.inheritance_column = nil
  default_scope { where(gone: false) }
end
class Note < ActiveRecord::Base
  belongs_to :subject, polymorphic: true
end
class Page < ActiveRecord::Base
  belongs_to :book
end
a = Shelf.create!(name: "a", code: "A")
b = Shelf.create!(name: "b", code: "B")
b1 = a.books.create!(title: "b1", shelf_code: "B")
b2 = a.novels.create!(title: "b2", gone: true)
b3 = b.books.create!(title: "c3", shelf_code: "A")
a.notes.create!(text: "on a")
b.notes.create!(text: "on b")
b1.notes.create!(text: "on b1")
b1.pages.create!(number: 1)
b3.pages.create!(number: 2)

SEEN = []
ActiveSupport::Notifications.subscribe("sql.active_record") do |event|
  p = event.payload
  puts "  #{p[:name]}: #{p[:sql]} #{p[:type_casted_binds].then { |b| b.respond_to?(:call) ? b.call : b }.inspect}" unless p[:name] == "SCHEMA"
end
def show(what)
  puts "#{what}:"
  r = yield
  puts "  #{r.is_a?(ActiveRecord::Base) ? [r.class, r.id, r.attributes.values.last(2)].inspect : r.inspect}"
rescue => e
  puts "  #{e.class}: #{e.message}", *("  #{[e.model, e.primary_key, e.id].inspect}" if e.is_a?(ActiveRecord::RecordNotFound))
end
def refused
  yield
rescue => e
  e.class
end
2.times do
  a = Shelf.find(a.id)
  b = Shelf.find(b.id)
  show("one") { a.books.find(1) }
  show("another owner") { b.books.find(3) }
  show("a String") { a.books.find("2") }
  show("with more in it") { a.books.find("1-the-first") }
  show("of another owner") { a.books.find(3) }
  show("none") { a.books.find(99) }
  show("not an id") { a.books.find("x") }
  show("too big") { a.books.find(10**30) }
  show("nil") { a.books.find(nil) }
  show("nothing") { a.books.find }
  show("an Array") { a.books.find([1]).map(&:title) }
  show("two") { a.books.find(1, 2).map(&:title) }
  show("a block") { a.books.find { |x| x.title == "b2" } }
  show("a subclass") { [a.novels.find(2), refused { a.novels.find(1) }] }
  show("a default scope") { a.kept.find(2) }
  show("unscoped") { Kept.unscoped { a.kept.find(2) } }
  show("another key") { a.coded.find(3) }
  show("a scope of its own") { b.named.find(3) }
  show("polymorphic") { [a.notes.find(1).text, refused { a.notes.find(3) }, b1.notes.find(3).text] }
  show("through") { [a.pages.find(1).number, refused { a.pages.find(2) }] }
  show("an extension's") { a.own.find(5) }
  show("scoping") { Book.where(title: "b2").scoping { a.books.find(1) } }
  show("loaded") { a.books.load; a.books.find(1) }
  show("loaded, with an inverse") { a.inversed.load; [a.inversed.find(1), a.inversed.find(3)] }
  show("a new owner") { Shelf.new.books.find(1) }
  show("its owner") { x = a.books.find(1); [x.shelf.equal?(a) || x.shelf == a, x.changed?, x.readonly?, x.strict_loading?] }
end
a = Shelf.strict_loading.find(1)
show("strict loading") { x = a.books.find(1); [x.strict_loading?, refused { x.pages.to_a }] }
c = Shelf.find(1)
c.books.find(1)
c.id = 2
show("the owner's key changed") { [c.books.find(3).title, refused { c.books.find(1) }] }
ActiveRecord::Base.cache do
  d = Shelf.find(1)
  show("cached") { [d.books.find(1).title, d.books.find(1).title] }
  Book.where(id: 1).update_all(title: "changed")
  show("written") { d.books.find(1).title }
end
