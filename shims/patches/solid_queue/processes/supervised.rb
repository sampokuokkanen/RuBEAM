# RuBEAM: the supervisor's registration by its id, as it's another thread's record (see
# registrable.after.rb), and no forks: the BEAM has none, so workers and dispatchers are
# threads of the supervisor's process (Solid Queue's `mode: :async`). The gem's file
# replaced, as its attr_reader would come before a method of this module.
module SolidQueue::Processes
  module Supervised
    extend ActiveSupport::Concern

    def supervised_by(process)
      @supervisor_id = process&.id
      process
    end

    def supervisor = @supervisor_id && SolidQueue::Process.find_by(id: @supervisor_id)

    private
      def set_procline
        procline "waiting"
      end

      def supervisor_went_away? = false
      def supervised? = !@supervisor_id.nil?

      def create_fork
        raise NotImplementedError, "RuBEAM can't fork: start Solid Queue with mode: :async (config.solid_queue / bin/jobs --mode async), which runs its workers as threads"
      end
  end
end
