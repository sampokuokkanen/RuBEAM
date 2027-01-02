# RuBEAM: records loaded through an association know their owner. Whether they have to take its
# mode of strict loading is asked once a load, not of each record. And all the records note their owner at once
# (Association#__note_inverses), when nothing that runs while they load could look at it: a callback, a preload, a block,
# a readonly! of the model's.
module ActiveRecord
  class AssociationRelation
    private
      def exec_queries
        marks = @association.__marks_strict_loading?
        if !marks && !readonly_value && strict_loading_value.nil? && !block_given? && includes_values.empty? && preload_values.empty? && eager_load_values.empty? && model.__loads_plainly?
          records = super
          records.each { |record| @association.set_inverse_instance_from_queries(record) } unless @association.__note_inverses(records)
          return records
        end

        super do |record|
          @association.set_inverse_instance_from_queries(record)
          @association.set_strict_loading(record) if marks
          yield record if block_given?
        end
      end
  end
end
