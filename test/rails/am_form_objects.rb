# several classes that include ActiveModel themselves: each runs its own validations
require "active_model"
require "active_support/concern"
module Fe
  extend ActiveSupport::Concern
  module ClassMethods
    def from(u) = new(u: u)
  end
end
class A
  include ActiveModel::Model
  include ActiveModel::Validations::Callbacks
  attr_accessor :t, :u
  before_validation :fix
  validates_presence_of :t
  private def fix = (self.t = t)
end
class B
  include ActiveModel::Model
  include ActiveModel::Validations::Callbacks
  attr_accessor :t, :u
  before_validation :fix
  validates_presence_of :t
  private def fix = (self.t = t.to_s)
end
class C
  include ActiveModel::Model
  include Fe
  attr_accessor :t, :u
  validates_presence_of :t
end
class D
  include ActiveModel::Model
  include ActiveModel::Validations::Callbacks
  attr_accessor :t, :u
  validates_presence_of :t
end
class E0
  include ActiveModel::Model
  include ActiveModel::Validations::Callbacks
  attr_accessor :t, :u
  before_validation :fix
  validates_presence_of :t
  private def fix = nil
end
class F
  include ActiveModel::Model
  include ActiveModel::Validations::Callbacks
  attr_accessor :t, :u
  validates_presence_of :t
  validate :more
  private def more
    errors.add(:u, "bad") unless u
  end
end
[A, B, C, D, E0, F].each { |k| o = k.new; p [k.name, o.valid?, o.errors.full_messages] }
