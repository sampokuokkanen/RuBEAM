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

# Corundum: `where(status: x)` and `order(:id)` give the same predicates and
# orderings each time but for the value, and a relation is a value here, so
# they're made once and the value is put in (Corundum::Native::Shape.fill).
# Rails looked up the table, the column's type, associations and aliases for
# each: 14 µs a call. The relation is as Rails makes it, for `to_sql`, `merge` and
# whatever else reads it. They're kept with find's statements, which go when the
# schema is loaded again, and only for columns of the model's own table with one
# plain value each.
module ActiveRecord
  class Relation
    alias_method :__rails_initialize, :initialize
    alias_method :__rails_where, :where
    alias_method :__rails_order, :order

    def initialize(model, table: nil, predicate_builder: nil, values: {})
      __rails_initialize(model, table: table, predicate_builder: predicate_builder, values: values)
      # (an alias of the table, in a join)
      @__own_table = table.nil? && predicate_builder.nil?
    end

    def where(*args)
      if @__own_table && args.length == 1 && (opts = args[0]).instance_of?(Hash) && (asked = __native__(:Shape, :asked, opts))
        predicates = __kept_predicates(asked[0], opts)
        if predicates
          relation = spawn
          relation.where_clause += WhereClause.new(__native__(:Shape, :fill, predicates, asked[1]))
          return relation
        end
      end
      __rails_where(*args)
    end

    def order(*args)
      if @__own_table && __native__(:Shape, :plain_order, args) && (orderings = __kept_orderings(args))
        relation = spawn
        relation.order_values |= orderings
        return relation
      end
      __rails_order(*args)
    end

    private
      def __kept_predicates(key, opts)
        cache = model.schema_context.find_by_statement_cache[true]
        found = cache[key]
        if found.nil?
          made = opts.keys.all? { |c| __own_column?(c.to_s) } ? build_where_clause(opts).instance_variable_get(:@predicates) : []
          found = __native__(:Shape, :template, made, opts) || false
          cache[key] = found
        end
        found
      end

      def __kept_orderings(args)
        cache = model.schema_context.find_by_statement_cache[true]
        key = [:order, args]
        found = cache[key]
        if found.nil?
          columns = args.flat_map { |a| a.is_a?(Hash) ? a.keys : a }
          # (an unknown column or direction: Rails says so)
          return unless columns.all? { |c| __own_column?(c.to_s) }

          found = preprocess_order_args(args.dup)
          cache[key] = found
        end
        found
      end

      def __own_column?(name)
        model.columns_hash.key?(name) && !model.attribute_aliases.key?(name) &&
          !model._reflect_on_association(name) && !model.reflect_on_aggregation(name)
      end
  end
end
