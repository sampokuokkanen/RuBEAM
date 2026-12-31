# RuBEAM: records loaded through an association know their owner. Whether they have to take its
# mode of strict loading is asked once a load, not of each record.
module ActiveRecord
  class AssociationRelation
    private
      def exec_queries
        marks = @association.__marks_strict_loading?
        super do |record|
          @association.set_inverse_instance_from_queries(record)
          @association.set_strict_loading(record) if marks
          yield record if block_given?
        end
      end
  end
end
