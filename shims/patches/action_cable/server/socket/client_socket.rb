# Corundum: the WebSocket is Bandit's, and its process this one
# (Corundum::Native::Cable). Rails' version drives the websocket-driver gem over
# a hijacked socket that an event loop reads. The states, what each allows, and
# what the event target hears are Rails'.
require "corundum/holder"

module ActionCable
  module Server
    class Socket
      class ClientSocket # :nodoc:
        include Corundum::Holder

        def self.determine_url(env)
          scheme = secure_request?(env) ? "wss:" : "ws:"
          "#{scheme}//#{env["HTTP_HOST"]}#{env["REQUEST_URI"]}"
        end

        def self.secure_request?(env)
          env["HTTPS"] == "on" || env["HTTP_X_FORWARDED_SSL"] == "on" || env["HTTP_X_FORWARDED_SCHEME"] == "https" ||
            env["HTTP_X_FORWARDED_PROTO"] == "https" || env["rack.url_scheme"] == "https"
        end

        CONNECTING = 0
        OPEN       = 1
        CLOSING    = 2
        CLOSED     = 3

        attr_reader :env, :url, :protocol

        def initialize(env, event_target, event_loop, protocols)
          @env = env
          @event_target = event_target
          @url = ClientSocket.determine_url(env)
          offered = env["HTTP_SEC_WEBSOCKET_PROTOCOL"].to_s.split(",").map(&:strip)
          @protocol = offered.find { |name| protocols.include?(name) }
          @ready_state = CONNECTING
        end

        def rack_response
          unless __native__(:Cable, :accept, ->(event, *args) { heard(event, args) }, @protocol)
            raise "Action Cable: this request can't become a WebSocket: it isn't Corundum's server that runs it"
          end
          [-1, {}, []]
        end

        def transmit(message)
          return false if @ready_state > OPEN

          case message
          when Numeric then __native__(:Cable, :push, "text", message.to_s)
          when String  then __native__(:Cable, :push, "text", message.to_s)
          when Array   then __native__(:Cable, :push, "binary", message.pack("C*"))
          else return false
          end
          true
        end

        def close(code = nil, reason = nil)
          code   ||= 1000
          reason ||= ""

          unless code == 1000 || (code >= 3000 && code <= 4999)
            raise ArgumentError, "Failed to execute 'close' on WebSocket: " \
                                "The code must be either 1000, or between 3000 and 4999. " \
                                "#{code} is neither."
          end

          @ready_state = CLOSING unless @ready_state == CLOSED
          __native__(:Cable, :close, code, reason)
        end

        def alive? = @ready_state == OPEN

        def heard(event, args)
          case event
          when "open"
            return unless @ready_state == CONNECTING
            @ready_state = OPEN
            @event_target.on_open
          when "message"
            @event_target.on_message(args[0]) if @ready_state == OPEN
          when "close"
            return if @ready_state == CLOSED
            @ready_state = CLOSED
            @event_target.on_close(*args)
          when "restart"
            @event_target.connection.close(reason: ActionCable::INTERNAL[:disconnect_reasons][:server_restart])
          end
        end
      end
    end
  end
end
