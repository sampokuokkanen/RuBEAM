class Post < ActiveRecord::Base
  has_many :events, as: :record, class_name: "Noticed::Event"
end
