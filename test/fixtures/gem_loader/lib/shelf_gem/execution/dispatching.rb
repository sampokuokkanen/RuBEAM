module ShelfGem
  class Execution
    module Dispatching
      def self.included(base) = base.extend(ClassMethods)
      module ClassMethods
        def go = "#{name} went"
      end
    end
  end
end
