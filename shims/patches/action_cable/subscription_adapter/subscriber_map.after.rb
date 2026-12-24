# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# adapter's subscribers, changed under its lock.
#
# A WebSocket's process has a map of its own subscribers, and says which streams
# it listens to (Corundum::Native::Cable). A broadcast goes to each process that
# listens, this one too if it's a WebSocket's: all get a stream's broadcasts in
# the order they were made. Without a server, subscribers in the process that
# broadcasts are called in place, as before.
require "corundum/holder"

module ActionCable
  module SubscriptionAdapter
    class SubscriberMap
      include Corundum::Holder

      # Decoded and encoded once, by whoever broadcasts, for every process
      class Broadcast
        include Corundum::Holder

        def initialize(payload, json = nil, decoded = nil)
          @payload = payload
          @json = json
          @decoded = decoded if json
        end

        def decoded
          @json ||= ActiveSupport::JSON.encode(@decoded = ActiveSupport::JSON.decode(@payload))
          @decoded
        end

        def json
          decoded
          @json
        end

        def encoded_for(identifier) = "{\"identifier\":#{ActiveSupport::JSON.encode(identifier)},\"message\":#{json}}"
      end

      alias_method :__rails_add_channel, :add_channel
      alias_method :__rails_remove_channel, :remove_channel

      def add_channel(channel, on_success)
        __native__(:Cable, :subscribe, channel, ->(payload, json, decoded) { __deliver(channel, payload, json, decoded) })
        __rails_add_channel(channel, on_success)
      end

      def remove_channel(channel)
        __native__(:Cable, :unsubscribe, channel)
        __rails_remove_channel(channel)
      end

      def broadcast(channel, message)
        if __native__(:Cable, :listened?, channel)
          shared = Broadcast.new(message)
          __native__(:Cable, :publish, channel, message, shared.json, shared.decoded)
        end
        __deliver(channel, message) unless __native__(:Cable, :here?)
      end

      def __deliver(channel, message, json = nil, decoded = nil)
        return unless @subscribers.key?(channel)

        shared = nil
        @subscribers[channel].dup.each do |subscriber|
          if subscriber.is_a?(BroadcastSubscriber)
            invoke_callback(subscriber, shared ||= Broadcast.new(message, json, decoded))
          else
            invoke_callback(subscriber, message)
          end
        end
      end
    end
  end
end
