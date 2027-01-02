# RuBEAM: the run and complete hooks share state through the wrapper
# (`target.send(:hook_state)[hook] = hook.run`), a hash changed in place on
# whatever hook_state returned. Here that is a copy, so complete hooks never
# saw what run hooks stored and never ran. The state is a cell
# (RuBEAM.Native.Cell), which every copy of the wrapper shares.
module ActiveSupport
  class ExecutionWrapper
    class RunHook # :nodoc:
      def before(target) = target.send(:__run_hook, hook)
    end

    class CompleteHook # :nodoc:
      def before(target) = target.send(:__complete_hook, hook)
      def after(target) = target.send(:__complete_hook, hook)
    end

    # Made in initialize: made lazily, on a copy, it would be lost with it.
    def initialize
      @_hook_state = __native__(:Cell, :map)
    end

    private
      def hook_state = @_hook_state

      def __run_hook(hook) = __native__(:Cell, :put_in, @_hook_state, hook, hook.run)

      def __complete_hook(hook)
        state = __native__(:Cell, :get_in, @_hook_state, hook)
        hook.complete(state[0]) if state
      end

      # (each request runs seven hooks, twice: not by the name of their method)
      def __invoke_filter(filter, how, value, scope, &block)
        case filter
        when RunHook then __run_hook(filter.hook)
        when CompleteHook then __complete_hook(filter.hook)
        else super
        end
      end
  end
end
