class Product < ActiveRecord::Base
  belongs_to :shop
  has_many :reviews
  scope :listed, -> { where(listed: true) }
end
