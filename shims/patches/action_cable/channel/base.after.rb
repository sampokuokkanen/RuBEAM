# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# stream handlers a channel gives the adapter hold the channel.
require "corundum/holder"

module ActionCable
  module Channel
    class Base
      include Corundum::Holder
    end
  end
end

# `current_user` in a channel asks the connection. In Rails each new channel is
# given a singleton method per identifier; an object has no methods of its own
# here, so the call is passed on when the channel has no such method. (A channel
# that defines a method named as an identifier keeps its own; in Rails the
# connection's wins.)
module ActionCable
  module Channel
    class Base
      def method_missing(name, *args)
        if args.empty? && connection.identifiers.include?(name)
          connection.public_send(name)
        else
          raise NoMethodError.new("undefined method '#{name}' for an instance of #{self.class}", name)
        end
      end

      def respond_to_missing?(name, include_private = false) = connection.identifiers.include?(name)

      def delegate_connection_identifiers = nil
    end
  end
end
