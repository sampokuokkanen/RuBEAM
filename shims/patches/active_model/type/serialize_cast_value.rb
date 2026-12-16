# frozen_string_literal: true

# Corundum: the default serialize_cast_value lives in the module itself (CRuby
# includes DefaultImplementation from an `included` hook unless the class has
# one), and the fast path is off: serialize_cast_value_compatible? compares
# where methods are defined in the ancestor chain, which compiled classes
# don't track. `serialize` is always correct, the fast path only skips a cast.
module ActiveModel
  module Type
    module SerializeCastValue # :nodoc:
      extend ActiveSupport::Concern

      module ClassMethods
        def serialize_cast_value_compatible?
          false
        end
      end

      def self.serialize(type, value)
        type.serialize(value)
      end

      def serialize_cast_value(value)
        value
      end

      def itself_if_serialize_cast_value_compatible
        nil
      end
    end
  end
end
