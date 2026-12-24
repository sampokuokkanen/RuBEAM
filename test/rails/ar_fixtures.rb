# Fixtures: YAML files into tables, with labels as ids and associations by label
require "active_record"
require "active_record/fixtures"
require "sqlite3"
require "tmpdir"
require "fileutils"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:authors) { |t| t.string :name; t.timestamps null: false }
  create_table(:books) { |t| t.string :title; t.integer :pages; t.belongs_to :author; t.json :tags }
end

class Author < ActiveRecord::Base
  has_many :books
end

class Book < ActiveRecord::Base
  belongs_to :author
end

dir = Dir.mktmpdir("corundum-fixtures")
FileUtils.mkdir_p("#{dir}/books")
File.write("#{dir}/authors.yml", "ann:\n  name: Ann\nbo:\n  id: 7\n  name: Bo\n")
File.write("#{dir}/books.yml", "DEFAULTS: &DEFAULTS\n  pages: 100\n\nfirst:\n  <<: *DEFAULTS\n  title: First\n  author: ann\n  tags: { a: 1 }\n")
File.write("#{dir}/books/more.yml", "second:\n  title: Second ($LABEL)\n  pages: 20\n  author_id: 7\n")

2.times { ActiveRecord::FixtureSet.create_fixtures(dir, ["authors", "books"]) }
p Author.count, Book.count
p Author.find(ActiveRecord::FixtureSet.identify(:ann)).name, Author.find(7).created_at.class
b = Book.find_by(title: "First")
p b.id == ActiveRecord::FixtureSet.identify("first"), b.pages, b.author.name, b.tags
p Book.where(author_id: 7).pluck(:title, :pages)


# (grouped calculations, over the fixtures' rows)
p Book.group(:pages).count, Book.group(:author_id, :pages).count.size, Book.group(:title).sum(:pages).values, Author.joins(:books).group(:name).count
p Book.group(:author).count.transform_keys(&:name)
FileUtils.rm_rf(dir)
