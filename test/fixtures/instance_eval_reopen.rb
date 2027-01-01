# `Const.instance_eval { def … }`: methods of the class itself.
module Ex
  module Shared
    module ClassMethods; end
    def self.included(k) = k.extend(ClassMethods)
  end
  class Base; include Shared; end
  class Sub < Base; end
  class Group; include Shared; class Cap < Group; end; end
  Shared.class_eval                { def terminal?; self.class.terminal? end }
  Shared::ClassMethods.class_eval  { def terminal?; true end }
  Sub.instance_eval                { def terminal?; false end }
  Group::Cap.instance_eval         { def terminal?; :cap end }
end
p Ex::Base.new.terminal?, Ex::Sub.new.terminal?, Ex::Group.terminal?, Ex::Group::Cap.new.terminal?
class Top; end
Top.instance_eval { def a = 1; def b(x) = x + a }
p Top.b(2)
x = Top.instance_eval { b(5) }
p x
