# RuBEAM: a session that's a Hash is a copy in `session = session env`: put back with what accepts? noted in it.
module Rack
  module Protection
    class SessionHijacking
      def accepts?(env)
        session = session env
        key     = options[:tracking_key]
        if session.include? key
          session[key].all? { |k, v| v == encode(env[k]) }
        else
          session[key] = options[:track].to_h { |k| [k, encode(env[k])] }
          env[options[:session_key]] = session if session.instance_of?(Hash)
          options[:track]
        end
      end
    end
  end
end
