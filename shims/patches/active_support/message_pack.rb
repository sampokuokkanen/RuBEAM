# frozen_string_literal: true

# corundum: msgpack is a C extension gem; ActiveSupport::MessagePack stays
# undefined, as in CRuby without the gem (`defined?(ActiveSupport::MessagePack)`
# is false and the message_pack serializers report themselves unavailable)
