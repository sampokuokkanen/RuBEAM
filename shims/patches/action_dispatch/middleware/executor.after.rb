
# Corundum: `finalize` is a lambda that sets a local it closes over
# (`completed = true`) and runs later, when the body is closed. Blocks capture
# values here, so the flag is a cell (Corundum.Native.Cell), shared by the
# lambda and every copy of it. Otherwise Rails' call, unchanged.
module ActionDispatch
  class Executor
    def call(env)
      state = @executor.run!(reset: true)

      completed = __native__(:Cell, :new, false)
      finalize = -> {
        next if __native__(:Cell, :get, completed)
        __native__(:Cell, :set, completed, true)
        state.complete!
      }

      if response_finished = env["rack.response_finished"]
        response_finished << proc { finalize.call }
      end

      begin
        response = @app.call(env)

        if env["action_dispatch.report_exception"]
          error = env["action_dispatch.exception"]
          @executor.error_reporter.report(error, handled: false, source: "application.action_dispatch")
        end

        if hijacked?(env, response)
          finalize.call
        elsif !response_finished
          response << ::Rack::BodyProxy.new(response.pop) { finalize.call }
        end
        returned = true
        response
      rescue Exception => error
        request = ActionDispatch::Request.new env
        backtrace_cleaner = request.get_header("action_dispatch.backtrace_cleaner")
        wrapper = ExceptionWrapper.new(backtrace_cleaner, error)
        @executor.error_reporter.report(wrapper.unwrapped_exception, handled: false, source: "application.action_dispatch")
        raise
      ensure
        if !returned && !response_finished
          finalize.call
        end
      end
    end
  end
end
