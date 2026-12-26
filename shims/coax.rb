# The coax gem (0.2) for RuBEAM. It replaces Action Cable's server with an event loop
# in C, for many connections under CRuby. Here Action Cable runs on the BEAM's
# processes already, so Coax keeps its configuration and changes nothing.
require "coax/configuration"

module Coax
  VERSION = "0.2.5"
  @configuration = Configuration.new

  class << self
    attr_reader :configuration

    def configure
      yield @configuration
    end

    def auto_configure!(**) = @configuration
    def install! = nil
    def engines = []
    def stats = {}
    def drain!(timeout: nil) = nil
    def shutdown!(drain: false) = nil

    # (already encoded: sent as it is)
    def broadcast_raw(stream, json) = ActionCable.server.broadcast(stream.to_s, json, coder: nil)
  end
end

require "coax/railtie" if defined?(Rails::Railtie)
