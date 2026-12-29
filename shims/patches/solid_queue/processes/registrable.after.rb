# RuBEAM: a record is read in the thread that made it only, and a process' registration
# is asked for by the thread that polls, the heartbeat's and the supervisor's. So its id
# is what they share, and each finds the row.
module SolidQueue::Processes
  module Registrable
    def process_id = @process_id

    private
      def process = @process_id && SolidQueue::Process.find_by(id: @process_id)

      def process=(record)
        @last_heartbeat_at = record&.last_heartbeat_at
        @process_id = record&.id
      end

      def register
        wrap_in_app_executor do
          self.process = SolidQueue::Process.register \
            kind: kind,
            name: name,
            pid: pid,
            hostname: hostname,
            supervisor: try(:supervisor),
            metadata: metadata.compact
        end
      end

      def registered? = !@process_id.nil?

      def heartbeat
        return unless registered?

        if (record = process)
          record.heartbeat
          @last_heartbeat_at = record.last_heartbeat_at
        else
          # Our registration is gone: a supervisor pruned it
          stop_to_be_replaced
        end
      rescue ActiveRecord::RecordNotFound
        stop_to_be_replaced
      rescue => error
        stop_to_be_replaced if presumed_dead?
        raise error
      end

      def presumed_dead?
        registered? && @last_heartbeat_at <= SolidQueue.process_alive_threshold.ago
      end
  end
end
