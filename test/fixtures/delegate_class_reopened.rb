# A class made with DelegateClass keeps its superclass when it's opened again
require "delegate"
class Parts < DelegateClass(Array)
  attr_reader :parts
  def initialize(*a)
    @parts = Array.new(*a)
    super(@parts)
  end
end

class Parts
  def twice = map { |x| x * 2 }
end

a = Parts.new(3, 7)
p a.size, a.twice, a.first, a.respond_to?(:each)
