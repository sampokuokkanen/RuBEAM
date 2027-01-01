# RuBEAM: `relation.merge!(other)` changes the relation through a Merger that
# holds it, a copy here: what the copy became is taken over. (As a statement the
# merge was lost: a preload ignored its association's scope)
module ActiveRecord
  module SpawnMethods
    def merge!(other)
      if other.is_a?(Hash)
        @values = Relation::HashMerger.new(self, other).merge.values
        __extend_by_values if @values.key?(:extending)
        self
      elsif other.is_a?(Relation)
        @values = Relation::Merger.new(self, other).merge.values
        @none = true if other.null_relation?
        __extend_by_values if @values.key?(:extending)
        self
      elsif other.respond_to?(:to_proc)
        instance_exec(&other)
      else
        raise ArgumentError, "#{other.inspect} is not an ActiveRecord::Relation"
      end
    end
  end
end
