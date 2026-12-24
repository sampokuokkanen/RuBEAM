# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# select list is worked out by a lambda, after the joins.
#
# And the records of a joined result are built from the leaves up. Rails goes
# row by row and adds to records its parents already hold; a record is a value
# here, so what its parent holds has to be complete. Each parent's rows are
# known first (group_by), then its children are built from theirs. As in Rails,
# a child that several parents share is built once, from all of its rows.
require "corundum/holder"

module ActiveRecord
  module Associations
    class JoinDependency
      include Corundum::Holder

      # (Rails fills the Hash it has just put in another one)
      def self.make_tree(associations) = walk_tree(associations, {})

      def self.walk_tree(associations, hash)
        case associations
        when Symbol, String
          hash[associations.to_sym] ||= {}
        when Reflection::AbstractReflection
          hash[associations] ||= {}
        when Array
          associations.each { |assoc| hash = walk_tree(assoc, hash) }
        when Hash
          associations.each { |k, v| hash[k] = v ? walk_tree(v, hash[k] || {}) : hash[k] || {} }
        else
          raise ConfigurationError, associations.inspect
        end
        hash
      end

      def instantiate(result_set, strict_loading_value, &block)
        primary_key = Array(join_root.primary_key).map { |column| aliases.column_alias(join_root, column) }
        column_aliases = aliases.column_aliases(join_root)
        column_names = result_set.columns.reject { |name| /\At\d+_r\d+\z/.match?(name) }

        if column_names.empty?
          column_types = EMPTY_HASH
        else
          column_types = result_set.column_types
          unless column_types.empty?
            attribute_types = join_root.attribute_types
            column_types = column_types.slice(*column_names).reject { |k, _| attribute_types.key?(k) }
          end
          column_aliases += column_names.map { |name| Aliases::Column.new(name, name) }
        end

        payload = { record_count: result_set.length, class_name: join_root.base_klass.name }
        primary_key_indexes = primary_key.map { |name| result_set.column_indexes.fetch(name) }
        remapper = ActiveModel::IndexedRow::Remapper.new(result_set.column_indexes, column_aliases.map(&:alias), column_aliases.map(&:name), join_root.base_klass.attributes_builder.indexes)

        ActiveSupport::Notifications.instrumenter.instrument("instantiation.active_record", payload) do
          @rows = result_set.indexed_rows.to_a
          @rows_by_id = {}
          @built = {}
          parents = @rows.group_by { |r| primary_key_indexes.empty? ? r.row : r.row.values_at(*primary_key_indexes) }
          records = parents.map do |_, rows|
            with_children(join_root.instantiate(remapper.build(rows.first), column_types, &block), join_root, rows, strict_loading_value)
          end
          @rows = @rows_by_id = @built = nil
          records
        end
      end

      private
        # ar_parent with its associations loaded from its rows
        def with_children(ar_parent, parent, rows, strict_loading_value)
          parent.children.each do |node|
            name = node.reflection.name
            collection = node.reflection.collection?

            if !collection && ar_parent.association_cached?(name)
              other = ar_parent.association(name)
              other.target = with_children(other.target, node, rows, strict_loading_value) unless other.target.nil?
              next
            end

            other = ar_parent.association(name)
            id_keys = primary_key_aliases(node)
            keys = id_keys || node.destination_key(parent.base_klass).map { |column| aliases.column_alias(node, column) }
            # (a singular association takes the first row's record)
            found = collection ? rows : rows.first(1)
            found = found.reject { |row| keys.any? { |key| row[key].nil? } }
            found = found.uniq { |row| id_keys.map { |key| row[key] } } if id_keys
            models = found.map { |row| child_model(other, node, row, id_keys, strict_loading_value) }

            if collection
              other.target = models
            elsif models.empty?
              other.loaded!
            else
              other.target = models.first
            end
          end

          ar_parent
        end

        def child_model(other, node, row, id_keys, strict_loading_value)
          return build_child(other, node, row, [row], strict_loading_value) if id_keys.nil?

          id = id_keys.map { |key| row[key] }
          @rows_by_id[node] ||= @rows.group_by { |r| id_keys.map { |key| r[key] } }
          @built[[node, id]] ||= build_child(other, node, row, @rows_by_id[node][id], strict_loading_value)
        end

        def build_child(other, node, row, rows, strict_loading_value)
          model = node.instantiate(remapper(node, row.indexes).build(row))
          model.strict_loading! if strict_loading_value
          other.set_inverse_instance(model)
          model = with_children(model, node, rows, strict_loading_value)
          model.readonly! if node.readonly?
          model.strict_loading! if node.strict_loading?
          model
        end
    end
  end
end
