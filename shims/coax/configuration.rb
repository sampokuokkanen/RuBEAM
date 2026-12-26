# (what an application sets is kept, and has no effect: see coax.rb)
module Coax
  class Configuration
    attr_accessor :enabled, :io_threads, :worker_threads, :ractor_workers, :ractor_default_channels, :heartbeat_interval_ms,
                  :max_write_queue_bytes, :max_frame_size, :max_connects_per_sec, :max_subscribes_per_sec, :max_pending_handshakes,
                  :max_subscriptions_per_connection, :max_pending_events, :max_pending_messages_per_connection,
                  :max_pending_bytes_per_connection, :max_pre_auth_messages, :drain_timeout, :hibernation, :strip_env, :logger

    def initialize
      @enabled = true
      @io_threads = 1
      @worker_threads = 4
      @ractor_workers = 0
      @ractor_default_channels = false
      @heartbeat_interval_ms = 3_000
      @max_write_queue_bytes = 512 * 1024
      @max_frame_size = 1024 * 1024
      @max_connects_per_sec = 0.0
      @max_subscribes_per_sec = 0.0
      @max_pending_handshakes = 10_000
      @max_subscriptions_per_connection = 1_024
      @max_pending_events = 65_536
      @max_pending_messages_per_connection = 128
      @max_pending_bytes_per_connection = 4 * 1024 * 1024
      @max_pre_auth_messages = 64
      @drain_timeout = 10
      @hibernation = true
      @strip_env = true
      @logger = nil
    end

    def heartbeat_interval = @heartbeat_interval_ms / 1000.0

    def heartbeat_interval=(seconds)
      @heartbeat_interval_ms = (seconds.to_f * 1000).round
    end

    def auto_configure!(**) = self
  end
end
