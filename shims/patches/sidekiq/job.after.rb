# RuBEAM: perform_inline runs the job as the middleware left it. A Hash is a value here, so
# the one that Sidekiq's own goes on with is the one it had before them.
module Sidekiq
  module Job
    class Setter
      def perform_inline(*args)
        config = Sidekiq.default_configuration
        job = normalize_item(@opts.merge("class" => @klass, "args" => args))
        unless config.client_middleware.empty?
          goes_on, job = config.client_middleware.__invoke(job["class"], job, job["queue"], config.redis_pool) { |now| now }
          return unless goes_on
        end
        verify_json(job)

        # (as a worker would get it)
        job = Sidekiq.load_json(Sidekiq.dump_json(job))
        worker = Object.const_get(job["class"]).new
        worker.jid = job["jid"]
        worker.bid = job["bid"] if worker.respond_to?(:bid)
        done = config.server_middleware.invoke(worker, job, job["queue"]) do |now|
          worker.perform(*(now || job)["args"])
          true
        end
        done ? true : nil
      end
      alias perform_sync perform_inline
    end
  end
end
