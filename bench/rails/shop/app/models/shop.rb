class Shop < ActiveRecord::Base
  has_many :products
  def to_param = "#{id}-#{slug}"
end
