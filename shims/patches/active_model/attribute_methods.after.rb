# Corundum: methods made at run time are found before the class's own
# `attr_reader`. Rails makes them in a module the class includes, where the
# class's own win: so one the class has isn't made.
module ActiveModel
  module AttributeMethods
    module ClassMethods
      private

      def instance_method_already_implemented?(method_name)
        @generated_attribute_methods&.method_defined?(method_name) || method_defined?(method_name, false)
      end
    end
  end
end
