
# RuBEAM: the cookie jar is one object for everybody who sets a cookie and the
# middleware that writes them (see RuBEAM::Holder). `env` is a value, so a jar
# made inside the app wouldn't be seen here: it's put there before the call.
require "rubeam/holder"

module ActionDispatch
  class Cookies
    class CookieJar
      include RuBEAM::Holder

      def unwritten? = !@committed && !(@set_cookies.empty? && @delete_cookies.empty?)
    end

    def call(env)
      cookie_jar = ActionDispatch::Request.new(env).cookie_jar
      env["action_dispatch.cookies"] = cookie_jar
      response = @app.call(env)

      if cookie_jar.unwritten?
        response = Rack::Response[*response]
        cookie_jar.write(response)
      end

      response.to_a
    end
  end
end
