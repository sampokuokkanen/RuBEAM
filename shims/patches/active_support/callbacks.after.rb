# frozen_string_literal: true

# Corundum: ActiveSupport::Callbacks runs each callback through a lambda taking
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
# CallbackChain); this replaces only run_callbacks. The order is master's:
# before and around callbacks in the order set, after callbacks reversed, and
# an around callback wraps everything set after it.
module ActiveSupport
  module Callbacks
    class Callback # :nodoc:
      def __if = @if
      def __unless = @unless
    end

    def run_callbacks(kind, type = nil, &block)
      chain = __callbacks[kind.to_sym]

      if chain.empty?
        block ? yield : nil
      else
        seq = __callbacks_sequence(chain, type)
        state = { halted: false, value: nil }
        state = __run_callback_sequence(seq, chain.config, state, &block)
        state[:value]
      end
    end

    private
      # master's compile_sequence, as plain hashes
      def __callbacks_sequence(chain, type)
        seq = { before: [], after: [], around: nil, nested: nil }

        chain.to_a.reverse_each do |cb|
          next unless type.nil? || type == cb.kind

          case cb.kind
          when :before then seq = seq.merge(before: [cb] + seq[:before])
          when :after then seq = seq.merge(after: seq[:after] + [cb])
          when :around then seq = { before: [], after: [], around: cb, nested: seq }
          end
        end

        seq
      end

      def __run_callback_sequence(seq, config, state, &block)
        seq[:before].each do |cb|
          next if state[:halted]
          next unless __callback_conditions?(cb, state[:value])

          halted = __callback_halts?(cb, config, state[:value])
          if halted
            state = state.merge(halted: true)
            halted_callback_hook(cb.filter, cb.name)
          end
        end

        around = seq[:around]
        if around.nil?
          state = state.merge(value: !state[:halted] && (!block || yield))
        elsif !__callback_conditions?(around, state[:value])
          state = __run_callback_sequence(seq[:nested], config, state, &block)
        else
          inner = state
          __invoke_callback(around, state[:value], __callback_scope(around)) do
            inner = __run_callback_sequence(seq[:nested], config, inner, &block)
            inner[:value]
          end
          state = inner
        end

        seq[:after].each do |cb|
          next if state[:halted] && config[:skip_after_callbacks_if_terminated]
          next unless __callback_conditions?(cb, state[:value])

          __invoke_callback(cb, state[:value], __callback_scope(cb))
        end

        state
      end

      def __callback_scope(cb)
        cb.current_scopes.join("_").to_sym
      end

      # true when the callback stopped the chain (`throw :abort`, or the
      # chain's own terminator)
      def __callback_halts?(cb, config, value)
        terminator = config[:terminator]

        if terminator.nil? || terminator.is_a?(CallbackChain::DefaultTerminator)
          terminate = true
          catch(:abort) do
            __invoke_callback(cb, value, __callback_scope(cb))
            terminate = false
          end
          terminate
        else
          result = __invoke_callback(cb, value, __callback_scope(cb))
          terminator.call(self, -> { result })
        end
      end

      def __callback_conditions?(cb, value)
        scope = __callback_scope(cb)
        cb.__if.all? { |c| __invoke_filter(c, value, scope) } &&
          cb.__unless.none? { |c| __invoke_filter(c, value, scope) }
      end

      def __invoke_callback(cb, value, scope, &block)
        __invoke_filter(cb.filter, value, scope, &block)
      end

      # master's CallTemplate, run on self
      def __invoke_filter(filter, value, scope, &block)
        case filter
        when Symbol
          send(filter, &block)
        when Conditionals::Value
          filter.call(self, value)
        when ::Proc
          case filter.arity
          when 2 then instance_exec(self, block, &filter)
          when 1, -2 then instance_exec(self, &filter)
          else instance_exec(&filter)
          end
        else
          filter.public_send(scope, self, &block)
        end
      end
  end
end
