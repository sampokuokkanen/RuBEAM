class Person < ActiveRecord::Base
  has_many :notifications, as: :recipient, class_name: "Noticed::Notification"
end
