# RuBEAM: a command is written in one go: the gem appends it to a buffer string by string,
# through a method it looks up for each.
class RedisClient
  module RESP3
    class << self
      alias_method :__dump, :dump

      def dump(command, buffer = nil)
        dumped = __native__(:Redis, :dump, command, buffer || "")
        dumped == :fallback ? __dump(command, buffer) : dumped
      end
    end
  end
end
