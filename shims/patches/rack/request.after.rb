# gem: rack 3
# RuBEAM: whether a request is secure, its host and its port are asked for each cookie and each link, and each time a
# loop in a loop looked for what a proxy may have added (2 us). Without any of those headers there's nothing to look for.
module Rack
  class Request
    module Helpers
      alias_method :__rack_forwarded_for, :forwarded_for
      alias_method :__rack_forwarded_port, :forwarded_port
      alias_method :__rack_forwarded_authority, :forwarded_authority
      alias_method :__rack_forwarded_scheme, :forwarded_scheme

      def forwarded_for
        __rack_forwarded_for if get_header(HTTP_X_FORWARDED_FOR) || get_header(HTTP_FORWARDED)
      end

      def forwarded_port
        __rack_forwarded_port if get_header(HTTP_X_FORWARDED_PORT) || get_header(HTTP_FORWARDED)
      end

      def forwarded_authority
        __rack_forwarded_authority if get_header(HTTP_X_FORWARDED_HOST) || get_header(HTTP_FORWARDED)
      end

      private

      def forwarded_scheme
        __rack_forwarded_scheme if get_header(HTTP_X_FORWARDED_PROTO) || get_header(HTTP_X_FORWARDED_SCHEME) || get_header(HTTP_FORWARDED)
      end
    end
  end
end
