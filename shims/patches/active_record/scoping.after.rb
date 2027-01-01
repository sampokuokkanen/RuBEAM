
# RuBEAM: the scopes in force are one object per thread, changed by
# `scoping` and read by every query in its block; as a value, `scoping` changed
# a copy, and the block's queries weren't scoped.
require "rubeam/holder"

module ActiveRecord
  module Scoping
    class ScopeRegistry
      include RuBEAM::Holder
    end
  end
end

# Asked by every find and every new record, nearly always with no scope in
# force: the model's name and its base class aren't looked up for that.
module ActiveRecord
  module Scoping
    class ScopeRegistry
      private
        alias_method :__rails_value_for, :value_for

        def value_for(scope_type, model, skip_inherited_scope = false)
          __rails_value_for(scope_type, model, skip_inherited_scope) unless scope_type.empty?
        end
    end
  end
end

# Every find and every new relation asks whether the model has its own `default_scope`; the
# answer is kept until a method is defined again.
require "active_record/scoping/default"

module ActiveRecord
  module Scoping
    module Default
      module ClassMethods
        def has_default_scope? # :nodoc:
          return true if default_scopes.any?

          key = [__native__(:Memo, :methods_version), self]
          own = __native__(:Memo, :get_shared, :own_default_scope, key)
          if :__missing__ == own
            own = !Base.is_a?(method(:default_scope).owner)
            __native__(:Memo, :put_shared, :own_default_scope, key, own)
          end
          own
        end

        alias_method :__rails_build_default_scope, :build_default_scope

        private def build_default_scope(relation = relation(), all_queries: nil)
          __rails_build_default_scope(relation, all_queries: all_queries) if has_default_scope?
        end
      end
    end
  end
end

# Asked by every find. A thread that never set a scope has no registry, and
# isn't given one to look in.
module ActiveRecord
  module Scoping
    class ScopeRegistry
      def self.current_scope(model, skip_inherited_scope = false)
        registry = ActiveSupport::IsolatedExecutionState[:active_record_scope_registry]
        registry.current_scope(model, skip_inherited_scope) if registry
      end
    end
  end
end
