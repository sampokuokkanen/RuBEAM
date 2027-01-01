# frozen_string_literal: true

# RuBEAM: Rails master's activerecord/lib/active_record/relation/delegation.rb
# without the per-model relation classes (DelegateCache, GeneratedRelationMethods,
# ClassSpecificRelation): see DelegateCache below.


module ActiveRecord
  module Delegation # :nodoc:
    class << self
      def delegated_classes
        [
          ActiveRecord::Relation,
          ActiveRecord::Associations::CollectionProxy,
          ActiveRecord::AssociationRelation,
          ActiveRecord::DisableJoinsAssociationRelation,
        ]
      end

      def uncacheable_methods
        @uncacheable_methods ||= (
          delegated_classes.flat_map(&:public_instance_methods) - ActiveRecord::Relation.public_instance_methods
        ).to_set.freeze
      end
    end

    # RuBEAM: no per-model Relation subclasses (Rails builds them at run time
    # with Class.new and generated delegators); every model uses the base
    # relation classes, whose method_missing forwards to the model in its scope.
    module DelegateCache # :nodoc:
      def self.delegate_base_methods = true

      def relation_delegate_class(klass) = klass

      def initialize_relation_delegate_cache
      end

      def generate_relation_method(method)
      end

      protected
        def include_relation_methods(delegate)
        end
    end

    extend ActiveSupport::Concern

    # This module creates compiled delegation methods dynamically at runtime, which makes
    # subsequent calls to that method faster by avoiding method_missing. The delegations
    # may vary depending on the model of a relation, so we create a subclass of Relation
    # for each different model, and the delegations are compiled into that subclass only.

    delegate :to_xml, :encode_with, :length, :each, :join, :intersect?,
             :[], :&, :|, :+, :-, :sample, :reverse, :rotate, :compact, :in_groups, :in_groups_of,
             :to_sentence, :to_fs, :to_formatted_s, :as_json,
             :shuffle, :split, :slice, :index, :rindex, to: :records

    delegate :primary_key, :with_connection, :connection, :table_name, :transaction, :sanitize_sql_like, :unscoped, :name, to: :model

    module ClassMethods # :nodoc:
      def create(model, ...)
        relation_class_for(model).new(model, ...)
      end

      private
        def relation_class_for(model)
          model.relation_delegate_class(self)
        end
    end

    private
      def respond_to_missing?(method, _)
        super || model.respond_to?(method)
      end

      def method_missing(method, ...)
        # (a scope, with none in force: shims/patches/active_record/scoping/named.after.rb)
        if (body = __native__(:Scopes, :body, __rubeam_env, model, method)) && !Scoping::ScopeRegistry.current_scope(model, true)
          __to_scope.__run_scope(body, ...)
        elsif model.respond_to?(method)
          scoping { model.public_send(method, ...) }
        else
          super
        end
      end
  end
end
