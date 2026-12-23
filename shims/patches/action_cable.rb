# Corundum: the files are declared, not found by Zeitwerk at run time: what a
# program uses is compiled with it.
require "active_support"
require "active_support/rails"

module ActionCable
  autoload :Configuration, "action_cable/configuration"
  autoload :Engine, "action_cable/engine"
  autoload :RemoteConnections, "action_cable/remote_connections"
  autoload :TestCase, "action_cable/test_case"
  autoload :TestHelper, "action_cable/test_helper"

  module Channel
    autoload :Base, "action_cable/channel/base"
    autoload :Broadcasting, "action_cable/channel/broadcasting"
    autoload :Callbacks, "action_cable/channel/callbacks"
    autoload :Naming, "action_cable/channel/naming"
    autoload :PeriodicTimers, "action_cable/channel/periodic_timers"
    autoload :Streams, "action_cable/channel/streams"
    autoload :TestCase, "action_cable/channel/test_case"
  end

  module Connection
    autoload :Authorization, "action_cable/connection/authorization"
    autoload :Base, "action_cable/connection/base"
    autoload :Callbacks, "action_cable/connection/callbacks"
    autoload :Identification, "action_cable/connection/identification"
    autoload :InternalChannel, "action_cable/connection/internal_channel"
    autoload :Subscriptions, "action_cable/connection/subscriptions"
    autoload :TestCase, "action_cable/connection/test_case"
  end

  module Helpers
    autoload :ActionCableHelper, "action_cable/helpers/action_cable_helper"
  end

  module Server
    autoload :Base, "action_cable/server/base"
    autoload :Broadcasting, "action_cable/server/broadcasting"
    autoload :Configuration, "action_cable/server/configuration"
    autoload :Connections, "action_cable/server/connections"
    autoload :Socket, "action_cable/server/socket"
    autoload :StreamEventLoop, "action_cable/server/stream_event_loop"
    autoload :TaggedLoggerProxy, "action_cable/server/tagged_logger_proxy"
    autoload :ThreadedExecutor, "action_cable/server/threaded_executor"
    autoload :WebSocketServer, "action_cable/server/web_socket_server"
    autoload :Worker, "action_cable/server/worker"

    class Socket
      autoload :ClientSocket, "action_cable/server/socket/client_socket"
      autoload :MessageBuffer, "action_cable/server/socket/message_buffer"
      autoload :Stream, "action_cable/server/socket/stream"
      autoload :WebSocket, "action_cable/server/socket/web_socket"
    end

    class Worker
      autoload :ActiveRecordConnectionManagement, "action_cable/server/worker/active_record_connection_management"
    end
  end

  module SubscriptionAdapter
    autoload :Async, "action_cable/subscription_adapter/async"
    autoload :Base, "action_cable/subscription_adapter/base"
    autoload :ChannelPrefix, "action_cable/subscription_adapter/channel_prefix"
    autoload :Inline, "action_cable/subscription_adapter/inline"
    autoload :PostgreSQL, "action_cable/subscription_adapter/postgresql"
    autoload :Redis, "action_cable/subscription_adapter/redis"
    autoload :SubscriberMap, "action_cable/subscription_adapter/subscriber_map"
    autoload :Test, "action_cable/subscription_adapter/test"
  end
end

# :include: ../README.md
module ActionCable
  require_relative "action_cable/version"
  require_relative "action_cable/deprecator"

  INTERNAL = {
    message_types: {
      welcome: "welcome",
      disconnect: "disconnect",
      ping: "ping",
      confirmation: "confirm_subscription",
      rejection: "reject_subscription"
    },
    disconnect_reasons: {
      unauthorized: "unauthorized",
      invalid_request: "invalid_request",
      server_restart: "server_restart",
      remote: "remote"
    },
    default_mount_path: "/cable",
    protocols: ["actioncable-v1-json", "actioncable-unsupported"].freeze
  }.freeze

  # Singleton instance of the server
  module_function def server
    @server ||= ActionCable::Server::Base.new
  end
end
