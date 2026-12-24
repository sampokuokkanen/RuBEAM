# A value read from a class and handed to a call that may change it goes back
# through the class's writer only when it did change
class Model
  class << self
    def label = @_label ||= "type"
    def label=(v)
      puts "label= #{v}"
      @_label = v
    end
    def tags = @_tags ||= ["a"]
    def tags=(v)
      @_tags = v
    end
  end
end

class Helper
  # changes its argument, now and then
  def except(list, more = false)
    list << "x" if more
    list.size
  end
  def grow = (@n = (@n || 0) + 1)
end

class User
  def initialize(m) = @model = m
  def quiet = Helper.new.except(@model.label)
  def same = Helper.new.except(@model.tags)
  def changed = Helper.new.except(@model.tags, true)
end

u = User.new(Model)
2.times { p u.quiet, u.same }
p u.changed, Model.tags, Model.label
p u.same
Model.tags << "y"
p Model.tags
