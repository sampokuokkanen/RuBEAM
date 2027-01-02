
# RuBEAM: the compiler turns `Post.where(id: x).order(:id).to_a` into a call
# of __kept_query with the chain in a block (RuBEAM.KeptQueries), and the same
# for `first`, `last`, `exists?` and `count`, for `pluck` of literal names
# (`ending` is then their array), and before `each { … }` and the like (:records: as written it's the relation). Its statement is kept as find's are, in the
# statement cache of the model's schema context, and later runs only bind the
# values.
module ActiveRecord
  module Querying
    def __kept_query(key, columns, values, ending)
      return __kept_end(yield(values), ending) if scope_attributes? || !__keepable?(values)

      with_connection do |connection|
        statement, nils = schema_context.find_by_statement_cache[connection.prepared_statements].compute_if_absent(key) do
          __kept_statement(key, columns, ending) do
            StatementCache.create(connection) do |params|
              found = yield(values.map { params.bind })
              # (`Post.first`: the block gives Post)
              (Class === found ? found.all : found).__kept_relation(ending)
            end
          end
        end
        if statement.nil? || nils && !__bound_plainly?(nils, values)
          __kept_end(yield(values), ending)
        else
          case ending
          when :to_a, :records then statement.__records(values, connection)
          when :first, :last then statement.__records(values, connection).first
          else __kept_answer(statement, values, connection, ending)
          end
        end
      end
    end

    # what isn't records
    def __kept_answer(statement, values, connection, ending)
      case ending
      when Array then __cast_plucked(statement.__rows(values, connection, "#{name} Pluck"), ending)
      when :exists? then !statement.__rows(values, connection, "#{name} Exists?").empty?
      else statement.__rows(values, connection, "#{name} Count").dig(0, 0) || 0
      end
    end

    # [the statement that the block makes, which of its values are asked about each time]; [] for a chain that has to run
    # as written: its SQL doesn't follow from the key alone, by the rules of Core::ClassMethods#find_by (or a model's own
    # `def self.where` may answer differently each time)
    def __kept_statement(key, columns, ending)
      return [] if deterministic_encrypted_attributes&.any? || (Array === ending && !__pluckable?(ending)) ||
        !columns.all? { |c| columns_hash.key?(c) && !reflect_on_aggregation(c) } ||
        ![:where, :order, :limit, :all, :first, :last, :exists?, :count, :pluck].all? { |m| ActiveRecord::Base.method(m).owner == method(m).owner }

      unequal = key.include?("not(")
      asked = columns.each_with_index.filter_map do |column, i|
        type = type_for_attribute(column)
        [i, type, unequal] if unequal || type.respond_to?(:subtype) || type.respond_to?(:normalizer)
      end
      [yield, asked.empty? ? nil : asked]
    end

    # Values are those that stay one `= ?`: nil, arrays, ranges, relations and records write other SQL.
    def __keepable?(values)
      values.all? { |v| Integer === v || String === v || Symbol === v || true == v || false == v }
    end

    # Whether each of these values is bound as it is. One that is nil to the database Rails writes as IS NULL
    # (QueryAttribute#nil?): a name that an enum doesn't have, a text that `normalizes` takes away. And one that the
    # column can't hold equals no row, which is what a statement answers then, but differs from all of them.
    def __bound_plainly?(asked, values)
      asked.all? do |i, type, unequal|
        type.serializable?(values[i]) ? !type.serialize(values[i]).nil? : !unequal
      end
    end

    private
      def __kept_end(relation, ending)
        case ending
        when :records then relation
        when :to_a then relation.to_a
        when :first then relation.first
        when :last then relation.last
        when Array then relation.pluck(*ending.map(&:to_sym))
        when :exists? then relation.exists?
        else relation.count
        end
      end

      # (an attribute's alias, or a name that isn't a column, goes Rails' way)
      def __pluckable?(names) = names.all? { |n| columns_hash.key?(n) && !attribute_aliases.key?(n) }

      # as type_cast_pluck_values does with the model's own columns
      def __cast_plucked(rows, names)
        types = names.map { |n| type_for_attribute(n) }
        return [] if rows.empty?

        __native__(:Record, :cast_rows, rows, types) || if types.size == 1
          rows.map { |row| types[0].deserialize(row[0]) }
        else
          rows.map { |row| types.each_with_index.map { |type, i| type.deserialize(row[i]) } }
        end
      end
  end

  class Relation
    # the relation whose query answers `ending`, as Rails makes it
    def __kept_relation(ending)
      case ending
      when :to_a, :records then self
      when :first then ordered_relation.limit(1)
      when :last then ordered_relation.limit(1).reverse_order!
      when Array
        plucked = spawn
        plucked.select_values = plucked.send(:arel_columns, ending.map(&:to_sym))
        plucked
      when :exists? then construct_relation_for_exists(:none)
      else
        counted = except(:order, :fallback_order).distinct!(false)
        counted.select_values = [Arel.star.count]
        counted
      end
    end
  end

  class StatementCache
    def __rows(params, connection, name) = __result(params, connection, name)&.rows || []

    # as a relation loads: `execute` is find's, which asks a find_by_sql of the model's own, and takes a RangeError of a
    # callback's for a value that the column can't hold
    def __records(params, connection, &block)
      result = __result(params, connection, @__name)
      result ? @model._load_from_sql(result, &block) : []
    end

    private
      def __result(params, connection, name)
        binds = @bind_map.bind(params)
        sql = @query_builder.sql_for(binds, connection)
        connection.select_all(sql, name, binds, preparable: true, allow_retry: @query_builder.retryable)
      rescue ::RangeError
        nil
      end
  end
end

# a chain written the same way on something that isn't a model
class BasicObject
  def __kept_query(_key, _columns, values, ending) = __kept_ending(yield(values), ending)

  # (`shop.products.order(:id).to_a`, for what isn't an association, or not one that's kept)
  def __kept_through(_key, _columns, values, ending, _models) = __kept_ending(yield(self, values), ending)

  def __kept_ending(found, ending)
    case ending
    when :records then found
    when :to_a then found.to_a
    when :first then found.first
    when :last then found.last
    when Array then found.pluck(*ending.map(&:to_sym))
    when :exists? then found.exists?
    else found.count
    end
  end
end

# RuBEAM: a load with no inheritance column and no find or
# initialize callbacks builds its records in one native call
# (RuBEAM.Native.Record.build_rows): each is the class's template with a copy
# of the first row's attribute set, holding its own row. What Rails does for
# each row (the callback checks and the template's key in the patch of
# instantiate_instance_of, the attribute set's initialize) is done once a load.
module ActiveRecord
  module Querying
    alias_method :__rails_load_from_sql, :_load_from_sql

    def _load_from_sql(result_set, &block) # :nodoc:
      inheritance, builder, key, name = __load_facts
      if !inheritance || result_set.empty? || result_set.includes_column?(inheritance)
        return __rails_load_from_sql(result_set, &block)
      end

      payload = { record_count: result_set.length, class_name: name }
      instrumenter = ActiveSupport::Notifications.instrumenter
      # (a block given may raise, which the event tells)
      open = instrumenter.__rubeam_open("instantiation.active_record", payload) unless block
      if open
        records = nil
        begin
          records = __build_records(result_set, builder, key)
        ensure
          instrumenter.__rubeam_close(open, "instantiation.active_record", payload)
        end
        return records
      end

      instrumenter.instrument("instantiation.active_record", payload) do
        records = __build_records(result_set, builder, key)
        # (with no callbacks to run after it, the block may as well run last)
        records.each(&block) if block
        records
      end
    end

    # What a load asks of its model, kept until it changes (RuBEAM.Native.Facts):
    # [inheritance column, attributes builder, the template's key, name]; [] for one with
    # find or initialize callbacks, or its own methods for these
    def __load_facts # :nodoc:
      facts = __native__(:Facts, :get, :load, self)
      return facts unless :__missing__ == facts

      plain = _find_callbacks.empty? && _initialize_callbacks.empty? && inheritance_column &&
        __rails_own?(:_load_from_sql, :inheritance_column, :attributes_builder, :primary_key, :strict_loading_by_default, :strict_loading_mode, :name)
      __native__(:Facts, :keep, :load, self,
        plain ? [inheritance_column, attributes_builder, [primary_key, strict_loading_by_default, strict_loading_mode], name] : [])
    end

    # no callback runs as its records are loaded
    def __loads_plainly? = !__load_facts.empty? # :nodoc:

    def __build_records(result_set, builder, key) # :nodoc:
      rows, indexes = result_set.__rubeam_laid_out(builder.indexes)
      __native__(:Record, :build_rows, self, key, rows, builder.build_from_row(rows[0], indexes)) ||
        rows.map { |row| instantiate_instance_of(self, row, indexes) }
    end
  end

  class Result
    def __rubeam_laid_out(column_map) # :nodoc:
      # (every `SELECT *`: a RowLayout finds the same, column by column)
      return [@rows, column_map] if __native__(:Record, :in_order?, @columns, column_map)
      layout = RowLayout.new(@columns, column_map, @column_types)
      [layout.__rubeam_as_is? ? @rows : @rows.map { |row| layout.build(row) }, layout.indexes]
    end

    class RowLayout
      def __rubeam_as_is? = @shuffle_lut.nil? # :nodoc:
    end
  end
end
