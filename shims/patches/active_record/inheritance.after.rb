
# Corundum: swapping in Class#new once the schema is loaded saves CRuby a call
# through Inheritance's `new`. Methods are compiled ahead of time here, and
# calling Inheritance's `new` gives the same result.
module ActiveRecord
  module Inheritance
    module ClassMethods
      private
        def optimize_new_allocation = nil
    end
  end
end
