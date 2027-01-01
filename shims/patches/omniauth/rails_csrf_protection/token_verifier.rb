# gem: omniauth-rails_csrf_protection 2
# RuBEAM: omniauth-rails_csrf_protection 2.0.1's token_verifier.rb (MIT), without the branch for
# Rails before 8.1: it chooses what the class includes and defines by Rails' version as it loads.
require "action_controller"

module OmniAuth
  module RailsCsrfProtection
    class TokenVerifier
      def self.config
        ActionController::Base.config
      end

      def config
        self.class.config
      end

      include ActionController::RequestForgeryProtection

      def call(env)
        dup._call(env)
      end

      def _call(env)
        @request = ActionDispatch::Request.new(env.dup)

        unless verified_request?
          raise ActionController::InvalidAuthenticityToken
        end
      end

      private

        attr_reader :request
        delegate :params, :session, to: :request
    end
  end
end
