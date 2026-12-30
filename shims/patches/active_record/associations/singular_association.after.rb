# RuBEAM: what changes an association asks first whether this thread may
# (association.after.rb)
module ActiveRecord
  module Associations
    class SingularAssociation
      alias_method :__rails_writer, :writer

      def writer(record)
        __changing
        __rails_writer(record)
      end

      alias_method :__rails_build, :build

      # (`rich_text || build_rich_text`: a new one where there's none is the thread's own)
      def build(attributes = nil, &block)
        __changing(building: true)
        __rails_build(attributes, &block)
      end

      private
        alias_method :__rails_create_record, :_create_record

        def _create_record(attributes, raise_error = false, &block)
          __changing
          __rails_create_record(attributes, raise_error, &block)
        end
    end
  end
end
