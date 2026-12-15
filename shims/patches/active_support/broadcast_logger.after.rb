
# corundum: a proc can't reassign the locals it captured; the "first logger
# yields the block, the others reuse its result" memo lives in a
# process-dictionary slot instead
module ActiveSupport
  class BroadcastLogger
    private
      def dispatch(method, *args, **kwargs, &block)
        if block_given?
          outer = block
          slot = [:__as_broadcast, (Thread.current[:__as_broadcast_n] = (Thread.current[:__as_broadcast_n] || 0) + 1)]
          block = proc { |*bargs, **bkwargs|
            memo = Thread.current[slot]
            if memo
              memo[0]
            else
              r = outer.call(*bargs, **bkwargs)
              Thread.current[slot] = [r]
              r
            end
          }
        end

        @broadcasts.map { |logger|
          logger.send(method, *args, **kwargs, &block)
        }.first
      end
  end
end
