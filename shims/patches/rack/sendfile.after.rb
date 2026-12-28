# RuBEAM: the file's body is closed by a block that has a copy of it, and closing
# changes the copy (@closed); that isn't read again, so it's said to be one.
module Rack
  class Sendfile
    def call(env)
      _, headers, body = response = @app.call(env)

      if body.respond_to?(:to_path)
        case type = variation(env)
        when /x-accel-redirect/i
          path = ::File.expand_path(body.to_path)
          if url = map_accel_path(env, path)
            headers[CONTENT_LENGTH] = "0"
            headers[type.downcase] = ::Rack::Utils.escape_path(url).gsub("?", "%3F")
            return [response[0], headers, sent_by_the_server(body)]
          else
            env[RACK_ERRORS].puts "x-accel-mapping header missing"
          end
        when /x-sendfile|x-lighttpd-send-file/i
          path = ::File.expand_path(body.to_path)
          headers[CONTENT_LENGTH] = "0"
          headers[type.downcase] = path
          return [response[0], headers, sent_by_the_server(body)]
        when "", nil
        else
          env[RACK_ERRORS].puts "Unknown x-sendfile variation: #{type.inspect}"
        end
      end
      response
    end

    private

    def sent_by_the_server(body)
      Rack::BodyProxy.new([]) do
        copy = body
        copy.close if copy.respond_to?(:close)
      end
    end
  end
end
