
# RuBEAM: the cookie jar is one object for everybody who sets a cookie and the
# middleware that writes them (see RuBEAM::Holder). `env` is a value, so a jar
# made inside the app wouldn't be seen here: it's put there before the call.
require "rubeam/holder"

module ActionDispatch
  class Cookies
    class CookieJar
      include RuBEAM::Holder

      def unwritten? = !@committed && !(@set_cookies.empty? && @delete_cookies.empty?)

      # The response's headers with the cookies set, which is all that Rack::Response changes of a page (it's made of the
      # headers one by one, and taken apart again). nil: what it does more for, left to it.
      def __written_to(status, headers, body) # :nodoc:
        return unless Integer === status && headers.instance_of?(::Rack::Headers) && @delete_cookies.empty? && instance_of?(CookieJar) &&
          (Array === body || body.instance_of?(ActionDispatch::Response::RackBody) || body.instance_of?(::Rack::BodyProxy)) &&
          !::Rack::Utils::STATUS_WITH_NO_ENTITY_BODY[status]

        written = headers["set-cookie"]
        @set_cookies.each do |name, value|
          next if @upgraded_cookies.include?(name) && request.session_options[:skip]
          next unless write_cookie?(value)

          cookie = ::Rack::Utils.set_cookie_header(name, value)
          written = written ? [*written, cookie] : cookie
        end
        headers["set-cookie"] = written if written
        headers
      end
    end

    # The encryptor follows from the application's settings: kept with what it was made of (the jar of each request
    # made two, their keys and five ciphers; RuBEAM.Native.Facts)
    class EncryptedKeyRotatingCookieJar
      # every setting that one is made of
      MADE_OF = [
        GENERATOR_KEY, SECRET_KEY_BASE, USE_AUTHENTICATED_COOKIE_ENCRYPTION, ENCRYPTED_COOKIE_CIPHER, AUTHENTICATED_ENCRYPTED_COOKIE_SALT,
        ENCRYPTED_COOKIE_SALT, ENCRYPTED_SIGNED_COOKIE_SALT, COOKIES_ROTATIONS, COOKIES_DIGEST
      ].freeze
      private_constant :MADE_OF

      private
        alias_method :__rails_encryptor, :encryptor

        def encryptor
          @encryptor ||= begin
            made_of = __native__(:Keys, :values, request.env, MADE_OF)
            kept = __native__(:Facts, :get, :cookie_encryptor, self.class)
            if kept == :__missing__
              __native__(:Facts, :keep, :cookie_encryptor, self.class, [made_of, __rails_encryptor])[1]
            elsif kept[0] == made_of
              kept[1]
            else
              __rails_encryptor
            end
          end
        end

        # (Rails' lambda sets a local of the method, which here it can't: in a cell)
        def parse(name, encrypted_message, purpose: nil)
          rotated = __native__(:Cell, :new, false)
          data = encryptor.decrypt_and_verify(encrypted_message, purpose: purpose, on_rotation: -> { __native__(:Cell, :set, rotated, true) })
          super(name, data, force_reserialize: __native__(:Cell, :get, rotated))
        rescue ActiveSupport::MessageEncryptor::InvalidMessage, ActiveSupport::MessageVerifier::InvalidSignature
          nil
        end
    end

    class SignedKeyRotatingCookieJar
      private
        def parse(name, signed_message, purpose: nil)
          rotated = __native__(:Cell, :new, false)
          data = verifier.verified(signed_message, purpose: purpose, on_rotation: -> { __native__(:Cell, :set, rotated, true) })
          super(name, data, force_reserialize: __native__(:Cell, :get, rotated))
        end
    end

    def call(env)
      cookie_jar = ActionDispatch::Request.new(env).cookie_jar
      env["action_dispatch.cookies"] = cookie_jar
      response = @app.call(env)

      if cookie_jar.unwritten?
        headers = cookie_jar.__written_to(response[0], response[1], response[2])
        return [response[0], headers, response[2]] if headers

        response = Rack::Response[*response]
        cookie_jar.write(response)
      end

      response.to_a
    end
  end
end
