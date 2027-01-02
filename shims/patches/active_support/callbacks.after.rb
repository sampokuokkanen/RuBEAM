# frozen_string_literal: true

# RuBEAM: ActiveSupport::Callbacks runs each callback through a lambda taking
# the target (`->(target, value) { target.send(:m) }`) and keeps the target in
# a shared Environment struct. With value semantics a callback that changes
# the target (a validation adding to `errors`, a before_save setting an
# attribute) changes only the lambda's copy. Here the chain runs inside the
# target's own method instead: symbol callbacks are `send`s on self, blocks are
# `instance_exec`s, and callback objects get self as an argument
# (`validator.validate(self)`), so each one updates self.
#
# Known gap: an around callback that changes the object itself and also
# yields to callbacks that change it keeps only its own changes (its copy and
# the block's copy diverge).
#
# Chains are still built by master's code (set_callback, skip_callback,
# CallbackChain); this replaces only how they run.
module ActiveSupport
  module Callbacks
    class Callback # :nodoc:
      def __if = @if
      def __unless = @unless

      # What running this callback needs, worked out once:
      # [filter, scope, [ifs, unlesses] or nil, how to call the filter, chain name]
      def __plan_entry
        f = @filter
        how =
          case f
          when Symbol then 0
          when Conditionals::Value then 1
          when ::Proc
            case f.arity
            when 2 then 2
            when 1, -2 then 3
            else 4
            end
          else 5
          end
        conds = @if.empty? && @unless.empty? ? nil : [@if, @unless]
        [f, current_scopes.join("_").to_sym, conds, how, @name]
      end
    end

    # RuBEAM: master compiles a chain into lambdas the first time it runs
    # and caches them in the chain. Here that cache would be class state
    # written during a request (persistent_term). The plan is built when the
    # chain is stored instead (set_callbacks, at boot), and a request only
    # walks it.
    class CallbackChain # :nodoc:
      def __plan(type)
        type.nil? && @__plan ? @__plan : __build_plan(type)
      end

      def __prepare_plan
        @__plan = __build_plan(nil)
        self
      end

      # master's compile_sequence, as nested arrays:
      # a node is [befores, around or nil, nested node, afters]
      def __build_plan(type)
        befores = []
        afters = []
        around = nil
        nested = nil
        @chain.reverse_each do |cb|
          next unless type.nil? || type == cb.kind

          e = cb.__plan_entry
          case cb.kind
          when :before then befores = [e] + befores
          when :after then afters = afters + [e]
          when :around
            nested = [befores, around, nested, afters]
            befores = []
            afters = []
            around = e
          end
        end
        terminator = @config[:terminator]
        terminator = nil if terminator.is_a?(DefaultTerminator)
        [[befores, around, nested, afters], @config[:skip_after_callbacks_if_terminated], terminator]
      end
    end

    module ClassMethods
      protected
        def set_callbacks(name, callbacks) # :nodoc:
          name = name.to_sym
          callbacks = callbacks.dup.__prepare_plan
          callback_sets = __callbacks.dup
          callbacks_was = callback_sets[name]
          if (callbacks_was.nil? || callbacks_was.empty?) && !callbacks.empty?
            alias_method("_run_#{name}_callbacks", "_run_#{name}_callbacks!")
          end
          callback_sets[name] = callbacks

          self.__callbacks = Ractors.try_make_shareable(callback_sets)
        end
    end

    def run_callbacks(kind, type = nil, &block)
      chain = __callbacks[kind.to_sym]

      if chain.empty?
        block ? yield : nil
      else
        plan = chain.__plan(type)
        __run_callback_node(plan[0], plan, false, nil, &block)[1]
      end
    end

    private
      # Returns [halted, value]. The order is master's: before and around
      # callbacks in the order set, after callbacks reversed, and an around
      # callback wraps everything set after it.
      def __run_callback_node(node, plan, halted, value, &block)
        terminator = plan[2]
        # (an entry taken apart once: `e[3]` walks the list to its fourth element, each time)
        node[0].each do |filter, scope, conds, how, name|
          break if halted
          next unless conds.nil? || __callback_conditions?(conds, scope, value)

          if __callback_halts?(filter, scope, how, terminator, value)
            halted = true
            halted_callback_hook(filter, name)
          end
        end

        around = node[1]
        if around.nil?
          value = !halted && (!block || yield)
        elsif around[2] && !__callback_conditions?(around[2], around[1], value)
          halted, value = __run_callback_node(node[2], plan, halted, value, &block)
        else
          inner = [halted, value]
          __invoke_filter(around[0], around[3], value, around[1]) do
            inner = __run_callback_node(node[2], plan, inner[0], inner[1], &block)
            inner[1]
          end
          halted, value = inner
        end

        unless halted && plan[1]
          node[3].each do |filter, scope, conds, how, _name|
            next unless conds.nil? || __callback_conditions?(conds, scope, value)

            __invoke_filter(filter, how, value, scope)
          end
        end

        [halted, value]
      end

      # true when the callback stopped the chain (`throw :abort`, or the
      # chain's own terminator; nil is master's DefaultTerminator)
      def __callback_halts?(filter, scope, how, terminator, value)
        if terminator.nil?
          # (nothing thrown is this)
          !__rubeam_undef?(catch(:abort) { __invoke_filter(filter, how, value, scope); __rubeam_undef })
        else
          result = __invoke_filter(filter, how, value, scope)
          terminator.call(self, -> { result })
        end
      end

      def __callback_conditions?(conds, scope, value)
        conds[0].all? { |c| __invoke_filter(c, nil, value, scope) } &&
          conds[1].none? { |c| __invoke_filter(c, nil, value, scope) }
      end

      # master's CallTemplate, run on self; `how` is from __plan_entry (nil:
      # work it out, for conditions)
      def __invoke_filter(filter, how, value, scope, &block)
        case how
        when 0 then send(filter, &block)
        when 1 then filter.call(self, value)
        when 2 then instance_exec(self, block, &filter)
        when 3 then instance_exec(self, &filter)
        when 4 then instance_exec(&filter)
        when 5 then filter.public_send(scope, self, &block)
        else
          case filter
          when Symbol then send(filter, &block)
          when Conditionals::Value then filter.call(self, value)
          when ::Proc
            case filter.arity
            when 2 then instance_exec(self, block, &filter)
            when 1, -2 then instance_exec(self, &filter)
            else instance_exec(&filter)
            end
          else filter.public_send(scope, self, &block)
          end
        end
      end
  end
end
