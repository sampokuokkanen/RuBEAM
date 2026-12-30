# RuBEAM: what changes an association asks first whether this thread may
# (association.after.rb)
module ActiveRecord
  module Associations
    class CollectionAssociation
      alias_method :__rails_build, :build

      def build(attributes = nil, &block)
        __changing
        __rails_build(attributes, &block)
      end

      alias_method :__rails_concat, :concat

      def concat(*records)
        __changing
        __rails_concat(*records)
      end

      alias_method :__rails_delete_all, :delete_all

      def delete_all(dependent = nil)
        shared = __changing
        result = __rails_delete_all(dependent)
        __native__(:Kept, :changed, self) if shared
        result
      end

      alias_method :__rails_destroy_all, :destroy_all

      def destroy_all
        __changing
        __rails_destroy_all
      end

      alias_method :__rails_delete, :delete

      def delete(*records)
        shared = __changing
        result = __rails_delete(*records)
        __native__(:Kept, :changed, self) if shared
        result
      end

      alias_method :__rails_destroy, :destroy

      def destroy(*records)
        shared = __changing
        result = __rails_destroy(*records)
        __native__(:Kept, :changed, self) if shared
        result
      end

      alias_method :__rails_replace, :replace

      def replace(other_array)
        shared = __changing
        result = __rails_replace(other_array)
        __native__(:Kept, :changed, self) if shared
        result
      end

      private
        alias_method :__rails_create_record, :_create_record

        def _create_record(attributes, raise = false, &block)
          __changing
          __rails_create_record(attributes, raise, &block)
        end

        alias_method :__rails_merge_target_lists, :merge_target_lists

        # (loading it brings the records that were already in it up to date: the thread's
        # copies of them)
        def merge_target_lists(persisted, memory)
          __rails_merge_target_lists(persisted, __native__(:Kept, :own, memory))
        end
    end
  end
end
