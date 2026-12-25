# frozen_string_literal: true

# RuBEAM: Rails makes this a deprecated-constant proxy (a Module subclass
# with its methods undefined, forwarding to ::Monitor). Plainly the class here,
# without the deprecation warning.
require "monitor"

module ActiveSupport
  module Concurrency
    LoadInterlockAwareMonitor = ::Monitor
  end
end
