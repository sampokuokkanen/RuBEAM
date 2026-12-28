# RuBEAM: `find` and `find_by` ask for their kept statement first. Rails gives the
# cache a block that would make it, and that block takes the keys and values
# along: built and passed down for each find, 4 of its 31 µs.
module ActiveRecord
  module Core
    module ClassMethods
      private
        alias_method :__rails_cached_find_by, :cached_find_by

        def cached_find_by(keys, values)
          with_connection do |connection|
            statement = schema_context.find_by_statement_cache[connection.prepared_statements][keys]
            if statement
              statement.execute(values.size == 1 && !values[0].is_a?(Array) ? values : values.flatten, connection).first
            else
              __rails_cached_find_by(keys, values)
            end
          end
        end
    end
  end
end
