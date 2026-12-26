# resque-pool manages worker processes it forks, and the Erlang VM can't fork
# itself: the gem loads (an app's Gemfile names it), and starting a pool raises.
module Resque
  class Pool
    UNSUPPORTED__ = "resque-pool forks its workers, which RuBEAM can't do: run the jobs in the server (config.active_job.queue_adapter = :async), or the pool with CRuby"

    class << self
      attr_accessor :term_behavior, :config_loader

      def after_prefork(&) = nil
      def after_prefork=(_block)
      end

      def run = raise(NotImplementedError, UNSUPPORTED__)
    end

    def initialize(*) = raise(NotImplementedError, UNSUPPORTED__)
  end
end
