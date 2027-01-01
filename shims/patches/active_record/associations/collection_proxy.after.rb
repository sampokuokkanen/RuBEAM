# RuBEAM: CollectionProxy delegates the query methods to its scope with
# `delegate(*delegate_methods, to: :scope)`, a list computed at load time.
# Methods made at run time can't replace the ones the proxy inherits from
# Relation, which are compiled (`author.posts.where(...)` ran Relation#where on
# the proxy and lost the condition), so the delegations are written here. The
# list is Rails master's; it's checked against what Rails computes at boot.
module ActiveRecord
  module Associations
    class CollectionProxy
      RUBEAM_DELEGATED = %i[_annotate! _eager_load! _extending! _fallback_order! _group! _having! _in_order_of! _includes! _joins! _left_outer_joins! _optimizer_hints! _order! _preload! _references! _regroup! _reorder! _reselect! _select! _unscope! _where! _with! _with_recursive! all and and! annotate annotate! annotate_values annotate_values= arel construct_join_dependency create_with create_with! create_with_value create_with_value= distinct distinct! distinct_on distinct_on! distinct_on_values distinct_on_values= distinct_value distinct_value= eager_load eager_load! eager_load_values eager_load_values= effective_order_values except excluding excluding! extending extending! extending_values extending_values= extensions extract_associated fallback_order fallback_order! fallback_order_values fallback_order_values= from from! from_clause from_clause= group group! group_values group_values= having having! having_clause having_clause= in_order_of includes includes! includes_values includes_values= invert_where invert_where! joins joins! joins_values joins_values= left_joins left_outer_joins left_outer_joins! left_outer_joins_values left_outer_joins_values= limit limit! limit_value limit_value= load_async lock lock! lock_value lock_value= merge merge! none none! null_relation? offset offset! offset_value offset_value= only optimizer_hints optimizer_hints! optimizer_hints_values optimizer_hints_values= or or! order order! order_values order_values= preload preload! preload_values preload_values= readonly readonly! readonly_value readonly_value= references references! references_values references_values= regroup regroup! reorder reorder! reordering_value reordering_value= reselect reselect! reverse_order reverse_order! reverse_order_value reverse_order_value= rewhere scoping select_values select_values= skip_preloading! skip_query_cache! skip_query_cache_value skip_query_cache_value= spawn strict_loading strict_loading! strict_loading_value strict_loading_value= structurally_compatible? table_name_qualified_unscope_values uniq! unscope unscope! unscope_values unscope_values= values values_for_merge where where! where_clause where_clause= with with! with_recursive with_recursive! with_recursive_value with_recursive_value= with_values with_values= without].freeze

      class << self
        # an association with methods of its own has a proxy class of its own
        # (RuBEAM.AssociationMethods)
        def rubeam_extended(model, name, proxy)
          @rubeam_proxies = (@rubeam_proxies || {}).merge([model.name, name] => proxy).freeze
        end

        def create(klass, association)
          if @rubeam_proxies
            reflection = association.reflection
            own = @rubeam_proxies[[reflection.active_record.name, reflection.name]]
          end
          (own || self).new(klass, association)
        end
      end

      def _annotate!(...) = scope._annotate!(...)
      def _eager_load!(...) = scope._eager_load!(...)
      def _extending!(...) = scope._extending!(...)
      def _fallback_order!(...) = scope._fallback_order!(...)
      def _group!(...) = scope._group!(...)
      def _having!(...) = scope._having!(...)
      def _in_order_of!(...) = scope._in_order_of!(...)
      def _includes!(...) = scope._includes!(...)
      def _joins!(...) = scope._joins!(...)
      def _left_outer_joins!(...) = scope._left_outer_joins!(...)
      def _optimizer_hints!(...) = scope._optimizer_hints!(...)
      def _order!(...) = scope._order!(...)
      def _preload!(...) = scope._preload!(...)
      def _references!(...) = scope._references!(...)
      def _regroup!(...) = scope._regroup!(...)
      def _reorder!(...) = scope._reorder!(...)
      def _reselect!(...) = scope._reselect!(...)
      def _select!(...) = scope._select!(...)
      def _unscope!(...) = scope._unscope!(...)
      def _where!(...) = scope._where!(...)
      def _with!(...) = scope._with!(...)
      def _with_recursive!(...) = scope._with_recursive!(...)
      def all(...) = scope.all(...)
      def and(...) = scope.and(...)
      def and!(...) = scope.and!(...)
      def annotate(...) = scope.annotate(...)
      def annotate!(...) = scope.annotate!(...)
      def annotate_values(...) = scope.annotate_values(...)
      def annotate_values=(v)
        scope.annotate_values = v
      end
      def arel(...) = scope.arel(...)
      def construct_join_dependency(...) = scope.construct_join_dependency(...)
      def create_with(...) = scope.create_with(...)
      def create_with!(...) = scope.create_with!(...)
      def create_with_value(...) = scope.create_with_value(...)
      def create_with_value=(v)
        scope.create_with_value = v
      end
      def distinct(...) = scope.distinct(...)
      def distinct!(...) = scope.distinct!(...)
      def distinct_on(...) = scope.distinct_on(...)
      def distinct_on!(...) = scope.distinct_on!(...)
      def distinct_on_values(...) = scope.distinct_on_values(...)
      def distinct_on_values=(v)
        scope.distinct_on_values = v
      end
      def distinct_value(...) = scope.distinct_value(...)
      def distinct_value=(v)
        scope.distinct_value = v
      end
      def eager_load(...) = scope.eager_load(...)
      def eager_load!(...) = scope.eager_load!(...)
      def eager_load_values(...) = scope.eager_load_values(...)
      def eager_load_values=(v)
        scope.eager_load_values = v
      end
      def effective_order_values(...) = scope.effective_order_values(...)
      def except(...) = scope.except(...)
      def excluding(...) = scope.excluding(...)
      def excluding!(...) = scope.excluding!(...)
      def extending(...) = scope.extending(...)
      def extending!(...) = scope.extending!(...)
      def extending_values(...) = scope.extending_values(...)
      def extending_values=(v)
        scope.extending_values = v
      end
      def extensions(...) = scope.extensions(...)
      def extract_associated(...) = scope.extract_associated(...)
      def fallback_order(...) = scope.fallback_order(...)
      def fallback_order!(...) = scope.fallback_order!(...)
      def fallback_order_values(...) = scope.fallback_order_values(...)
      def fallback_order_values=(v)
        scope.fallback_order_values = v
      end
      def from(...) = scope.from(...)
      def from!(...) = scope.from!(...)
      def from_clause(...) = scope.from_clause(...)
      def from_clause=(v)
        scope.from_clause = v
      end
      def group(...) = scope.group(...)
      def group!(...) = scope.group!(...)
      def group_values(...) = scope.group_values(...)
      def group_values=(v)
        scope.group_values = v
      end
      def having(...) = scope.having(...)
      def having!(...) = scope.having!(...)
      def having_clause(...) = scope.having_clause(...)
      def having_clause=(v)
        scope.having_clause = v
      end
      def in_order_of(...) = scope.in_order_of(...)
      def includes(...) = scope.includes(...)
      def includes!(...) = scope.includes!(...)
      def includes_values(...) = scope.includes_values(...)
      def includes_values=(v)
        scope.includes_values = v
      end
      def invert_where(...) = scope.invert_where(...)
      def invert_where!(...) = scope.invert_where!(...)
      def joins(...) = scope.joins(...)
      def joins!(...) = scope.joins!(...)
      def joins_values(...) = scope.joins_values(...)
      def joins_values=(v)
        scope.joins_values = v
      end
      def left_joins(...) = scope.left_joins(...)
      def left_outer_joins(...) = scope.left_outer_joins(...)
      def left_outer_joins!(...) = scope.left_outer_joins!(...)
      def left_outer_joins_values(...) = scope.left_outer_joins_values(...)
      def left_outer_joins_values=(v)
        scope.left_outer_joins_values = v
      end
      def limit(...) = scope.limit(...)
      def limit!(...) = scope.limit!(...)
      def limit_value(...) = scope.limit_value(...)
      def limit_value=(v)
        scope.limit_value = v
      end
      def load_async(...) = scope.load_async(...)
      def lock(...) = scope.lock(...)
      def lock!(...) = scope.lock!(...)
      def lock_value(...) = scope.lock_value(...)
      def lock_value=(v)
        scope.lock_value = v
      end
      def merge(...) = scope.merge(...)
      def merge!(...) = scope.merge!(...)
      def none(...) = scope.none(...)
      def none!(...) = scope.none!(...)
      def null_relation?(...) = scope.null_relation?(...)
      def offset(...) = scope.offset(...)
      def offset!(...) = scope.offset!(...)
      def offset_value(...) = scope.offset_value(...)
      def offset_value=(v)
        scope.offset_value = v
      end
      def only(...) = scope.only(...)
      def optimizer_hints(...) = scope.optimizer_hints(...)
      def optimizer_hints!(...) = scope.optimizer_hints!(...)
      def optimizer_hints_values(...) = scope.optimizer_hints_values(...)
      def optimizer_hints_values=(v)
        scope.optimizer_hints_values = v
      end
      def or(...) = scope.or(...)
      def or!(...) = scope.or!(...)
      def order(...) = scope.order(...)
      def order!(...) = scope.order!(...)
      def order_values(...) = scope.order_values(...)
      def order_values=(v)
        scope.order_values = v
      end
      def preload(...) = scope.preload(...)
      def preload!(...) = scope.preload!(...)
      def preload_values(...) = scope.preload_values(...)
      def preload_values=(v)
        scope.preload_values = v
      end
      def readonly(...) = scope.readonly(...)
      def readonly!(...) = scope.readonly!(...)
      def readonly_value(...) = scope.readonly_value(...)
      def readonly_value=(v)
        scope.readonly_value = v
      end
      def references(...) = scope.references(...)
      def references!(...) = scope.references!(...)
      def references_values(...) = scope.references_values(...)
      def references_values=(v)
        scope.references_values = v
      end
      def regroup(...) = scope.regroup(...)
      def regroup!(...) = scope.regroup!(...)
      def reorder(...) = scope.reorder(...)
      def reorder!(...) = scope.reorder!(...)
      def reordering_value(...) = scope.reordering_value(...)
      def reordering_value=(v)
        scope.reordering_value = v
      end
      def reselect(...) = scope.reselect(...)
      def reselect!(...) = scope.reselect!(...)
      def reverse_order(...) = scope.reverse_order(...)
      def reverse_order!(...) = scope.reverse_order!(...)
      def reverse_order_value(...) = scope.reverse_order_value(...)
      def reverse_order_value=(v)
        scope.reverse_order_value = v
      end
      def rewhere(...) = scope.rewhere(...)
      def scoping(...) = scope.scoping(...)
      def __to_scope = scope.clone # :nodoc:
      def select_values(...) = scope.select_values(...)
      def select_values=(v)
        scope.select_values = v
      end
      def skip_preloading!(...) = scope.skip_preloading!(...)
      def skip_query_cache!(...) = scope.skip_query_cache!(...)
      def skip_query_cache_value(...) = scope.skip_query_cache_value(...)
      def skip_query_cache_value=(v)
        scope.skip_query_cache_value = v
      end
      def spawn(...) = scope.spawn(...)
      def strict_loading(...) = scope.strict_loading(...)
      def strict_loading!(...) = scope.strict_loading!(...)
      def strict_loading_value(...) = scope.strict_loading_value(...)
      def strict_loading_value=(v)
        scope.strict_loading_value = v
      end
      def structurally_compatible?(...) = scope.structurally_compatible?(...)
      def table_name_qualified_unscope_values(...) = scope.table_name_qualified_unscope_values(...)
      def uniq!(...) = scope.uniq!(...)
      def unscope(...) = scope.unscope(...)
      def unscope!(...) = scope.unscope!(...)
      def unscope_values(...) = scope.unscope_values(...)
      def unscope_values=(v)
        scope.unscope_values = v
      end
      def values(...) = scope.values(...)
      def values_for_merge(...) = scope.values_for_merge(...)
      def where(...) = scope.where(...)
      def where!(...) = scope.where!(...)
      def where_clause(...) = scope.where_clause(...)
      def where_clause=(v)
        scope.where_clause = v
      end
      def with(...) = scope.with(...)
      def with!(...) = scope.with!(...)
      def with_recursive(...) = scope.with_recursive(...)
      def with_recursive!(...) = scope.with_recursive!(...)
      def with_recursive_value(...) = scope.with_recursive_value(...)
      def with_recursive_value=(v)
        scope.with_recursive_value = v
      end
      def with_values(...) = scope.with_values(...)
      def with_values=(v)
        scope.with_values = v
      end
      def without(...) = scope.without(...)
    end
  end
end

module ActiveRecord
  module Associations
    class CollectionProxy
      own = public_instance_methods(false) - RUBEAM_DELEGATED
      want = [QueryMethods, SpawnMethods].flat_map { |klass| klass.public_instance_methods(false) } - own - [:select] +
        [:scoping, :values, :values_for_merge, :load_async]
      # (one this Rails doesn't have, being older or newer, is a NoMethodError when it's called)
      unless (want - RUBEAM_DELEGATED).empty?
        raise NotImplementedError, "RuBEAM: CollectionProxy's delegated methods changed in Rails " \
          "(new: #{(want - RUBEAM_DELEGATED).inspect}): " \
          "update shims/patches/active_record/associations/collection_proxy.after.rb"
      end
    end
  end
end
