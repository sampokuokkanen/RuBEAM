# frozen_string_literal: true

# RuBEAM: the class body asks which version of the responders gem there is, and defines
# methods for the old ones. Rails master needs a new one, which has the two settings.
module Devise
  module Controllers
    class Responder < ActionController::Responder
      self.error_status = :ok
      self.redirect_status = :found
    end
  end
end
