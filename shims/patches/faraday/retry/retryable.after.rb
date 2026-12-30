# RuBEAM: as the gem's, but for the `rescue`: `errmatch` is the list of exceptions, not a
# matcher (middleware.after.rb). A name in it is looked up when something is raised, as there.
module Faraday
  module Retryable
    def with_retries(env:, options:, retries:, body:, errmatch:)
      yield
    rescue *retried_exceptions(errmatch) => e
      exhausted_retries(options, env, e) if retries_zero?(retries, env, e)

      if retries.positive? && retry_request?(env, e)
        retries -= 1
        rewind_files(body)
        if (sleep_amount = calculate_sleep_amount(retries + 1, env))
          options.retry_block.call(
            env: env,
            options: options,
            retry_count: options.max - (retries + 1),
            exception: e,
            will_retry_in: sleep_amount
          )
          sleep sleep_amount
          retry
        end
      end

      raise unless e.is_a?(Faraday::RetriableResponse)

      e.response
    end

    private

    def retried_exceptions(exceptions)
      exceptions.filter_map { |ex| ex.is_a?(Module) ? ex : (Object.const_get(ex.to_s) if Object.const_defined?(ex.to_s)) }
    end
  end
end
