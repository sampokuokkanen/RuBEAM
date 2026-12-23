# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# batch loads a loader's records, and its branch reads them from it.
require "corundum/holder"

module ActiveRecord
  module Associations
    class Preloader
      class Association
        include Corundum::Holder

        # (Rails appends to the Array it has just put in the Hash, which is a copy
        # here: the longer one is put back)
        def load_records(raw_records = nil)
          @records_by_owner = {}.compare_by_identity
          raw_records ||= loader_query.records_for([self])
          @preloaded_records = raw_records.select do |record|
            assignments = false

            owners_by_key[destination_key_value(record)]&.each do |owner|
              entries = @records_by_owner[owner] || []

              if reflection.collection? || entries.empty?
                @records_by_owner[owner] = entries + [record]
                assignments = true
              end
            end

            assignments
          end
        end
      end
    end
  end
end
