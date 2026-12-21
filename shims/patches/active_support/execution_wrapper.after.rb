# Corundum: the run and complete hooks share state through the wrapper
# (`target.send(:hook_state)[hook] = hook.run`), a hash changed in place on
# whatever hook_state returned. Here that is a copy, so complete hooks never
# saw what run hooks stored and never ran. The state is a cell
# (Corundum.Native.Cell), which every copy of the wrapper shares.
module ActiveSupport
  class ExecutionWrapper
    class RunHook # :nodoc:
      def before(target)
        state = target.send(:hook_state)
        __native__(:Cell, :set, state, __native__(:Cell, :get, state).merge(hook => hook.run))
      end
    end

    class CompleteHook # :nodoc:
      def before(target)
        hook_state = __native__(:Cell, :get, target.send(:hook_state))
        if hook_state.key?(hook)
          hook.complete hook_state[hook]
        end
      end

      def after(target) = before(target)
    end
  end

  # Made in initialize: made lazily, on a copy, it would be lost with it.
  class ExecutionWrapper
    def initialize
      @_hook_state = __native__(:Cell, :new, {})
    end
  end

  class ExecutionWrapper
    private
      def hook_state = @_hook_state
  end
end
