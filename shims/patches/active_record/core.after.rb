# RuBEAM: a `find` asks its model for the primary key, scopes, its own
# default_scope and the statements it keeps, and hands the cache a block that would make
# the statement, with the keys and values in it: 9 of its 31 µs. The settings are kept
# until one changes (RuBEAM.Native.Facts), and the statement is asked for first.
module ActiveRecord
  module Core
    module ClassMethods
      alias_method :__rails_initialize_find_by_cache, :initialize_find_by_cache

      # (the facts below hold the old one)
      def initialize_find_by_cache # :nodoc:
        made = __rails_initialize_find_by_cache
        __native__(:Notify, :bump)
        made
      end

      def find(*ids, &block) # :nodoc:
        id = ids[0]
        if ids.length == 1 && !block && (Integer === id || String === id) && !Scoping::ScopeRegistry.current_scope(self)
          keys, statements = __find_facts
          if keys
            found = with_connection do |connection|
              statement = statements[connection.prepared_statements][keys]
              statement ? statement.execute(ids, connection).first : cached_find_by(keys, ids)
            end
            return found if found
            raise RecordNotFound.new("Couldn't find #{name} with '#{primary_key}'=#{id.inspect}", name, primary_key, id)
          end
        end

        # (as Rails has it, for a model whose settings aren't all its own. Its `super`
        # is Querying's, which is this)
        return all.find(*ids, &block) if ids.length != 1 || block || primary_key.nil? || scope_attributes? || StatementCache.unsupported_value?(id)

        cached_find_by([primary_key], [id]) ||
          raise(RecordNotFound.new("Couldn't find #{name} with '#{primary_key}'=#{id.inspect}", name, primary_key, id))
      end

      # [[primary key], the kept statements]; [] for a model whose find Rails has to do
      def __find_facts # :nodoc:
        facts = __native__(:Facts, :get, :find, self)
        return facts unless :__missing__ == facts

        plain = String === primary_key && !has_default_scope? &&
          __rails_own?(:primary_key, :scope_attributes?, :current_scope, :schema_context, :with_connection)
        __native__(:Facts, :keep, :find, self, plain ? [[primary_key], schema_context.find_by_statement_cache] : [])
      end

      # Does the model have these methods from Rails? One of its own may answer
      # differently each time.
      def __rails_own?(*names) # :nodoc:
        names.all? { |m| method(m).owner == Base.method(m).owner }
      end

      # does the model have a strict_loading! of its own, that Rails would call on each record of an association?
      def __own_strict_loading? # :nodoc:
        own = __native__(:Facts, :get, :own_strict_loading, self, :methods)
        return own unless :__missing__ == own
        __native__(:Facts, :keep, :own_strict_loading, self, instance_method(:strict_loading!).owner != Core, :methods)
      end

      # [whether any record of the model's may be marked for strict loading, its mode]
      def __strict_loading_facts # :nodoc:
        facts = __native__(:Facts, :get, :strict_loading, self)
        return facts unless :__missing__ == facts
        __native__(:Facts, :keep, :strict_loading, self,
          [strict_loading_by_default || _has_attribute?(inheritance_column) || __own_strict_loading?, strict_loading_mode])
      end

      private
        alias_method :__rails_relation, :relation

        # A model's new relation, a value, is the same one until a setting changes. One by its type (STI) is asked
        # whether default scopes are ignored now, and a model's own descends_from_active_record? each time: Rails' way.
        def relation
          kept = __native__(:Facts, :get, :relation, self)
          return kept || __rails_relation unless :__missing__ == kept

          plain = !finder_needs_type_condition? && __rails_own?(:descends_from_active_record?, :finder_needs_type_condition?, :arel_table, :predicate_builder)
          __native__(:Facts, :keep, :relation, self, plain && __rails_relation) || __rails_relation
        end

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
