# RuBEAM: a relation's SQL is remembered by its shape (RuBEAM::Native::Shape):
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

# RuBEAM: `where(status: x)` and `order(:id)` give the same predicates and
# orderings each time but for the value, and a relation is a value here, so
# they're made once and the value is put in (RuBEAM::Native::Shape.fill).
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
    alias_method :__rails_spawn, :spawn

    def initialize(model, table: nil, predicate_builder: nil, values: {})
      __rails_initialize(model, table: table, predicate_builder: predicate_builder, values: values)
      # (an alias of the table, in a join)
      @__own_table = table.nil? && predicate_builder.nil?
    end

    # A relation that hasn't been read holds nothing that its copy would have to forget, and is a value: it's its own copy.
    def spawn
      __native__(:Shape, :copy, self) ||
        (@delegate_to_model && !Scoping::ScopeRegistry.current_scope(model, true) && __native__(:Shape, :copy_in_scope, self)) ||
        __rails_spawn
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

# RuBEAM: a relation's values, `where_clause` and the rest. Rails writes these
# methods as text for each name of VALUE_METHODS and evals it, and a method
# made while the program boots is looked up at each call, where a compiled one is
# called: `Post.order(:id).last` calls 24. These are the same methods, in the class
# itself, before Rails' own in QueryMethods. A name Rails adds is still there, as Rails
# makes it.
module ActiveRecord
  class Relation
    def includes_values = @values.fetch(:includes, FROZEN_EMPTY_ARRAY)
    def eager_load_values = @values.fetch(:eager_load, FROZEN_EMPTY_ARRAY)
    def preload_values = @values.fetch(:preload, FROZEN_EMPTY_ARRAY)
    def select_values = @values.fetch(:select, FROZEN_EMPTY_ARRAY)
    def group_values = @values.fetch(:group, FROZEN_EMPTY_ARRAY)
    def order_values = @values.fetch(:order, FROZEN_EMPTY_ARRAY)
    def fallback_order_values = @values.fetch(:fallback_order, FROZEN_EMPTY_ARRAY)
    def joins_values = @values.fetch(:joins, FROZEN_EMPTY_ARRAY)
    def left_outer_joins_values = @values.fetch(:left_outer_joins, FROZEN_EMPTY_ARRAY)
    def references_values = @values.fetch(:references, FROZEN_EMPTY_ARRAY)
    def extending_values = @values.fetch(:extending, FROZEN_EMPTY_ARRAY)
    def unscope_values = @values.fetch(:unscope, FROZEN_EMPTY_ARRAY)
    def optimizer_hints_values = @values.fetch(:optimizer_hints, FROZEN_EMPTY_ARRAY)
    def annotate_values = @values.fetch(:annotate, FROZEN_EMPTY_ARRAY)
    def with_values = @values.fetch(:with, FROZEN_EMPTY_ARRAY)
    def distinct_on_values = @values.fetch(:distinct_on, FROZEN_EMPTY_ARRAY)
    def limit_value = @values.fetch(:limit, nil)
    def offset_value = @values.fetch(:offset, nil)
    def lock_value = @values.fetch(:lock, nil)
    def readonly_value = @values.fetch(:readonly, nil)
    def reordering_value = @values.fetch(:reordering, nil)
    def strict_loading_value = @values.fetch(:strict_loading, nil)
    def reverse_order_value = @values.fetch(:reverse_order, nil)
    def distinct_value = @values.fetch(:distinct, nil)
    def create_with_value = @values.fetch(:create_with, FROZEN_EMPTY_HASH)
    def skip_query_cache_value = @values.fetch(:skip_query_cache, nil)
    def with_recursive_value = @values.fetch(:with_recursive, nil)
    def where_clause = @values.fetch(:where, WhereClause.empty)
    def having_clause = @values.fetch(:having, WhereClause.empty)
    def from_clause = @values.fetch(:from, FromClause.empty)

    def includes_values=(value)
      assert_modifiable!
      @values[:includes] = value
    end

    def eager_load_values=(value)
      assert_modifiable!
      @values[:eager_load] = value
    end

    def preload_values=(value)
      assert_modifiable!
      @values[:preload] = value
    end

    def select_values=(value)
      assert_modifiable!
      @values[:select] = value
    end

    def group_values=(value)
      assert_modifiable!
      @values[:group] = value
    end

    def order_values=(value)
      assert_modifiable!
      @values[:order] = value
    end

    def fallback_order_values=(value)
      assert_modifiable!
      @values[:fallback_order] = value
    end

    def joins_values=(value)
      assert_modifiable!
      @values[:joins] = value
    end

    def left_outer_joins_values=(value)
      assert_modifiable!
      @values[:left_outer_joins] = value
    end

    def references_values=(value)
      assert_modifiable!
      @values[:references] = value
    end

    def extending_values=(value)
      assert_modifiable!
      @values[:extending] = value
    end

    def unscope_values=(value)
      assert_modifiable!
      @values[:unscope] = value
    end

    def optimizer_hints_values=(value)
      assert_modifiable!
      @values[:optimizer_hints] = value
    end

    def annotate_values=(value)
      assert_modifiable!
      @values[:annotate] = value
    end

    def with_values=(value)
      assert_modifiable!
      @values[:with] = value
    end

    def distinct_on_values=(value)
      assert_modifiable!
      @values[:distinct_on] = value
    end

    def limit_value=(value)
      assert_modifiable!
      @values[:limit] = value
    end

    def offset_value=(value)
      assert_modifiable!
      @values[:offset] = value
    end

    def lock_value=(value)
      assert_modifiable!
      @values[:lock] = value
    end

    def readonly_value=(value)
      assert_modifiable!
      @values[:readonly] = value
    end

    def reordering_value=(value)
      assert_modifiable!
      @values[:reordering] = value
    end

    def strict_loading_value=(value)
      assert_modifiable!
      @values[:strict_loading] = value
    end

    def reverse_order_value=(value)
      assert_modifiable!
      @values[:reverse_order] = value
    end

    def distinct_value=(value)
      assert_modifiable!
      @values[:distinct] = value
    end

    def create_with_value=(value)
      assert_modifiable!
      @values[:create_with] = value
    end

    def skip_query_cache_value=(value)
      assert_modifiable!
      @values[:skip_query_cache] = value
    end

    def with_recursive_value=(value)
      assert_modifiable!
      @values[:with_recursive] = value
    end

    def where_clause=(value)
      assert_modifiable!
      @values[:where] = value
    end

    def having_clause=(value)
      assert_modifiable!
      @values[:having] = value
    end

    def from_clause=(value)
      assert_modifiable!
      @values[:from] = value
    end
  end
end

# RuBEAM: `Post.extending(M)`. An object gets methods by being of another class, compiled with
# the program: a relation's class with M, for each M that a call of extending names
# (Compiler.Extends). In Rails' order: of `extending(A, B)`, A's methods come before B's.
module ActiveRecord
  class Relation
    def _extending!(modules, &block)
      if block
        raise NotImplementedError, "extending { … }: a relation can't be given methods by a block here. Put them in a module and write extending(TheModule)"
      end

      self.extending_values |= modules.flatten
      __extend_by_values
      self
    end

    # (the values of another relation come without its methods: see merge!)
    def __extend_by_values
      extending_values.reverse_each { |mod| self.__extend(mod) unless is_a?(mod) }
      self
    end

    # (AssociationScope gives an association's own modules as one Array: those are the proxy's methods here)
    def extending!(*modules, &block)
      _extending!(modules, &block)
    rescue NotImplementedError
      raise if block || !(modules.size == 1 && modules[0].is_a?(Array))
      self.extending_values |= modules.flatten
      self
    end
  end
end

# RuBEAM: a scope's block, run on this relation (see scoping/named.after.rb)
module ActiveRecord
  class Relation
    alias_method :__rails_exec_scope, :_exec_scope

    def _exec_scope(*args, **options, &body) # :nodoc:
      return __rails_exec_scope(*args, **options, &body) if Scoping::ScopeRegistry.current_scope(model, true)
      __run_scope(body, *args, **options)
    end

    def __to_scope = clone # :nodoc:

    # (with @delegate_to_model, as Rails: a block in it may put a scope in force, which is then asked for)
    def __run_scope(body, *args, **options) # :nodoc:
      @delegate_to_model = true
      __native__(:Shape, :out_of_scope, instance_exec(*args, **options, &body) || self)
    end
  end
end

# RuBEAM: the same, with the writes next to each other, which are then one (a relation is reset each time it's copied, by
# every `where` and `order`)
module ActiveRecord
  class Relation
    def reset
      @future_result&.cancel
      @future_result = nil
      @delegate_to_model = false
      @to_sql = nil
      @arel = nil
      @loaded = nil
      @should_eager_load = nil
      @offsets = nil
      @take = nil
      @cache_keys = nil
      @cache_versions = nil
      @records = nil
      self
    end
  end
end
