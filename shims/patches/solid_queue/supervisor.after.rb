# RuBEAM: `rubeam serve` compiles in a process of its own, which boots the app and ends
# (RUBEAM_PREPARE). Workers started there would take jobs from the database the server
# uses and end in the middle of them: `start` returns nil there.
module SolidQueue
  class Supervisor
    class << self
      def start(**options)
        return unless ENV["RUBEAM_PREPARE"].to_s.empty?

        SolidQueue.supervisor = true
        configuration = Configuration.new(**options)

        if configuration.valid?
          configuration.warnings.full_messages.each { |warning| SolidQueue.logger.warn(warning) }

          klass = configuration.mode.fork? ? ForkSupervisor : AsyncSupervisor
          klass.new(configuration).tap(&:start)
        else
          abort configuration.errors.full_messages.join("\n") + "\nExiting..."
        end
      end
    end
  end
end
