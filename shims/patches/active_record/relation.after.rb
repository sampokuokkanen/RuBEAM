# Corundum: a relation's SQL is remembered by its shape (Corundum::Native::Shape):
# the conditions, order and joins without their values. A relation of a shape
# seen before goes to the database with the SQL and its values, and no Arel tree
# is built: that was 30 of a query's 175 µs. Rails builds what the native doesn't
# know, and each shape's first query.
module ActiveRecord
  class Relation
    private
      alias_method :__rails_exec_main_query, :exec_main_query

      def exec_main_query(async: false)
        return __rails_exec_main_query(async: async) if async || @none || @arel || eager_loading? || ActiveRecord.shuffle_unordered_selects

        model.with_connection do |c|
          sql, binds, preparable, retryable = __kept_sql(c)
          if sql
            c.select_all(sql, "#{model.name} Load", binds, preparable: preparable, allow_retry: retryable)
          else
            __rails_exec_main_query
          end
        end
      end

      # [sql, binds, preparable, retryable], or nil when Rails has to build the query
      def __kept_sql(c)
        return unless c.prepared_statements && c.visitor.instance_of?(Arel::Visitors::SQLite)

        found = __native__(:Shape, :find, model, @values)
        return if found == :fallback || __columns_listed?

        sql, second, third = found
        if sql
          # (IS NULL or 1=0 in the SQL)
          return if second.any? { |b| __not_bound?(b) }
          return found
        end
        return if where_clause.contradiction? || !__joins_plain?

        sql, binds, preparable, retryable = c.to_sql_and_binds(arel)
        __native__(:Shape, :store, second, third, sql, binds, preparable, retryable) if binds.none? { |b| __not_bound?(b) }
        nil
      end

      def __not_bound?(b) = b.nil? || (ActiveModel::Attribute === b && b.respond_to?(:unboundable?) && b.unboundable?)

      # (SELECT "posts"."id", … instead of a star: it changes with the schema)
      def __columns_listed?
        context = model.schema_context
        context.ignored_columns.any? || model.enumerate_columns_in_select_statements || context.only_columns.any?
      end

      # Joins by name whose SQL follows from the name: an association's scope or
      # a default scope is code, and may write other SQL each time.
      def __joins_plain?
        (joins_values + left_outer_joins_values).all? do |j|
          next true unless Symbol === j

          r = model._reflect_on_association(j)
          r && !r.has_scope? && !r.polymorphic? &&
            r.chain.all? { |c| !c.has_scope? && c.klass.default_scopes.empty? && !c.klass.finder_needs_type_condition? }
        end
      end
  end
end
