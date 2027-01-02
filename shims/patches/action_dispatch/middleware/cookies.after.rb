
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

    # The encryptor follows from the application's settings: kept with what it was made of (the jar of each request
    # made two, their keys and five ciphers; RuBEAM.Native.Facts)
    class EncryptedKeyRotatingCookieJar
      private
        alias_method :__rails_encryptor, :encryptor

        def encryptor
          @encryptor ||= begin
            # (asked of the request, not read from its env: an app may have a salt or a secret for each tenant)
            made_of = [
              request.key_generator, request.secret_key_base, request.use_authenticated_cookie_encryption, encrypted_cookie_cipher,
              request.authenticated_encrypted_cookie_salt, request.encrypted_cookie_salt, request.encrypted_signed_cookie_salt,
              request.cookies_rotations.encrypted, digest
            ]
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
        response = Rack::Response[*response]
        cookie_jar.write(response)
      end

      response.to_a
    end
  end
end
