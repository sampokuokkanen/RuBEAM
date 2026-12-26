# the coax gem: its configuration is kept
require "coax"
Coax.configure do |c|
  c.worker_threads = 2
  c.heartbeat_interval = 1.5
end
p Coax.configuration.worker_threads, Coax.configuration.heartbeat_interval_ms, Coax.configuration.enabled, Coax.stats
