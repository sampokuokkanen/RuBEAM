
# RuBEAM: `products.listed` is the scope's block, run on a copy of the relation. Rails comes to it by setting the relation
# as the model's current scope, calling the model's method, which takes the current scope for its own, and setting none
# while the block runs: all so that the block's queries don't see it. With no scope in force (see scoping.after.rb) there's
# nothing to set, and nothing to set back (Relation#__run_scope; the blocks are kept by RuBEAM.Native.Scopes).
module ActiveRecord
  module Scoping
    module Named
      module ClassMethods
        alias_method :__rails_scope, :scope

        def scope(name, body, &block)
          made = __rails_scope(name, body, &block)
          # (one with methods of its own, or that isn't a block: Rails' way)
          __native__(:Scopes, :keep, __rubeam_env, self, name.to_sym, block || !body.is_a?(Proc) ? false : body)
          made
        end
      end
    end
  end
end
