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

    public
      # RuBEAM: each request runs seven of them, twice: a list made beforehand, and a hook run without going by the name of
      # its method. (Each in a catch of its own: what the hooks before it set in the wrapper stays when it throws.)
      def run_callbacks(kind, type = nil, &block)
        steps = __callbacks[kind.to_sym].__hook_steps
        return super if steps.nil? || type || block

        halted = false
        steps[0].each do |how, filter, scope, callback, name|
          break if halted

          unless __rubeam_undef?(catch(:abort) { __hook_step(how, filter, scope); __rubeam_undef })
            halted = true
            halted_callback_hook(callback, name)
          end
        end
        steps[1].each { |how, filter, scope| __hook_step(how, filter, scope) }
        !halted
      end

    private
      def __hook_step(how, filter, scope)
        case how
        when :run then __run_hook(filter)
        when :complete then __complete_hook(filter)
        else __invoke_filter(filter, how, nil, scope)
        end
      end
  end

  module Callbacks
    class CallbackChain # :nodoc:
      alias_method :__prepare_whole_plan, :__prepare_plan

      # (made as the chain is stored, as the plan is)
      def __prepare_plan
        __prepare_whole_plan
        @__hook_steps = __build_hook_steps
        self
      end

      def __hook_steps = @__hook_steps

      # [[how, what, scope, callback, name] of each before, of each after]; nil: with none, an around, a condition or a terminator of its own
      def __build_hook_steps
        (befores, around, nested, afters), skips, terminator = @__plan
        return if empty? || around || nested || skips || terminator || (@name != :run && @name != :complete)

        [befores, afters].map do |entries|
          entries.map do |filter, scope, conds, how, name|
            return if conds
            case filter
            when ExecutionWrapper::RunHook then [:run, filter.hook, scope, filter, name]
            when ExecutionWrapper::CompleteHook then [:complete, filter.hook, scope, filter, name]
            else [how, filter, scope, filter, name]
            end
          end
        end
      end
    end
  end
end
