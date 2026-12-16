require "active_support"
require "active_model"
class Person
  include ActiveModel::Model
  include ActiveModel::Attributes
  include ActiveModel::Dirty
  attribute :name, :string
  attribute :age, :integer, default: 18
  attribute :admin, :boolean, default: false
  validates :name, presence: true, length: { maximum: 10 }
  validates :age, numericality: { greater_than: 0 }
  validate :no_bob
  def no_bob
    errors.add(:name, "can't be Bob") if name == "Bob"
  end
end
class Job
  extend ActiveModel::Callbacks
  define_model_callbacks :run
  before_run { puts "before" }
  after_run :done
  def done = puts("after")
  def go = run_callbacks(:run) { puts "run" }
end
x = Person.new(name: "Ann", age: "42", admin: "1")
p x.name, x.age, x.admin, x.valid?, x.attributes
x.age = "7"
p x.age, x.age_changed?, x.changed
y = Person.new(age: -1)
p y.valid?, y.errors.full_messages
z = Person.new(name: "Bob")
p z.valid?, z.errors.full_messages, z.errors[:name]
p Person.attribute_names, Person.model_name.plural
p x.respond_to?(:admin=), Person.method_defined?(:age_was)
Job.new.go
