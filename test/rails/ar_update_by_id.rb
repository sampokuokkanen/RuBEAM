require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:users) { |t| t.string :name } }
class User < ActiveRecord::Base
  validates :name, presence: true
end
a = User.create!(name: "a"); b = User.create!(name: "b")
p User.update(a.id, name: "x").name, User.find(a.id).name
p User.update([a.id, b.id], [{ name: "y" }, { name: "z" }]).map(&:name), User.order(:id).pluck(:name)
User.update(name: "all"); p User.order(:id).pluck(:name)
p User.update!(b.id, { name: "bb" }).name
p((begin; User.update!(b.id, name: ""); rescue ActiveRecord::RecordInvalid => e; e.message; end))
p User.where(name: "bb").update(name: "cc").size, User.where(name: "cc").update(b.id, name: "dd").name, User.order(:id).pluck(:name)
