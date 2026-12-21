class Base
  def self.inherited(sub)
    sub.instance_variable_set(:@from, caller_locations.map { |l| l.absolute_path || l.path }.first)
    super
  end
  def self.from = @from
end
class App < Base
end
p File.basename(App.from)
def where = caller(0).first
p where.include?(File.basename(__FILE__))
p [1, 1, 2].tap(&:uniq!)
module Kernel
  def class_eval(*args, &block) = singleton_class.class_eval(*args, &block)
end
class K; end
p K.class_eval { name }
