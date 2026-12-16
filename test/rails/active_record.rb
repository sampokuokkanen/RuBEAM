require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :users do |t|
    t.string :name, null: false
    t.integer :age
    t.timestamps
  end
end

class User < ActiveRecord::Base
  validates :name, presence: true
end

u = User.create!(name: "ann", age: 30)
p u.id, u.name, u.persisted?
User.create(name: "bob", age: 20)
p User.count
p User.where("age > ?", 25).pluck(:name)
p User.order(:age).map(&:name)
x = User.new
p x.valid?, x.errors.full_messages
b = User.find_by(name: "bob")
b.update!(age: 21)
p User.find(b.id).age
b.destroy
p User.count
