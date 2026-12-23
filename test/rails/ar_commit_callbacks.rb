# transactional callbacks by action, store accessors, and records saved with
# the record that belongs to them
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:as) { |t| t.string :n; t.text :m; t.integer :c } ; create_table(:bs) { |t| t.integer :a_id } }
class A < ActiveRecord::Base
  store :m, accessors: [:x], coder: ActiveRecord::Coders::JSON
  has_many :bs, autosave: false
  after_update_commit :uc, if: -> { puts "cond n=#{n_previously_changed?} m=#{m_previously_changed?}"; n_previously_changed? || m_previously_changed? }
  after_create_commit { puts "created" }
  after_update { puts "updated" }
  def uc = puts("update commit")
end
class B < ActiveRecord::Base
  belongs_to :a, autosave: true
end
a = A.new(n: "x", m: nil)
a.x = true
a.save!
p a.m
puts "--- found again"
A.find(a.id).tap { |b| p b.changed?; b.save! }
puts "--- belongs_to"
B.create!(a: a)
puts "--- new through belongs_to"
B.create!(a: A.new(n: "y"))
puts "--- change"
a.update!(n: "z")

class C < ActiveRecord::Base
  self.table_name = "bs"
  belongs_to :a, optional: true, foreign_key: :a_id
  after_commit { puts "C commit" }
end
puts "--- order"
c = C.create!(a: A.new(n: "w"))
p c.a_id == c.a.id, c.a.persisted?
puts "--- a transaction"
A.transaction { A.create!(n: "q"); puts "in" }
puts "--- rolled back"
A.transaction { A.create!(n: "q"); raise ActiveRecord::Rollback }
p A.count
b = B.new
b.a = A.new(n: "later")
p b.a.new_record?, b.association(:a).updated?
b.save!
p A.find(b.a_id).n
a.destroy
