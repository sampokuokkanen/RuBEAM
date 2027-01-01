
# rubeam: a proc can't reassign the locals it captured; the "first logger
# yields the block, the others reuse its result" memo lives in a
# process-dictionary slot instead
module ActiveSupport
  class BroadcastLogger
    # A logger is a value: what's set on each is set on a copy of it, so the
    # broadcast keeps the changed ones (Rails changes them in `each`)
    def local_level=(level)
      @broadcasts = @broadcasts.map { |logger| logger.local_level = level if logger.respond_to?(:local_level=); logger }
    end

    def level=(level)
      @broadcasts = @broadcasts.map { |logger| logger.level = level; logger }
    end

    def sev_threshold=(level)
      @broadcasts = @broadcasts.map { |logger| logger.sev_threshold = level; logger }
    end

    def formatter=(formatter)
      @broadcasts = @broadcasts.map { |logger| logger.formatter = formatter; logger }
    end

    def debug! = @broadcasts = @broadcasts.map { |logger| logger.debug!; logger }
    def info! = @broadcasts = @broadcasts.map { |logger| logger.info!; logger }
    def warn! = @broadcasts = @broadcasts.map { |logger| logger.warn!; logger }
    def error! = @broadcasts = @broadcasts.map { |logger| logger.error!; logger }
    def fatal! = @broadcasts = @broadcasts.map { |logger| logger.fatal!; logger }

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
