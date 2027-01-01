# frozen_string_literal: true

# RuBEAM: oauth2 loads auth-sanitizer under a namespace of its own, made at run time
# (AnonymousLoader), so as to define no constant Auth. Programs are compiled as a whole
# here, so it's loaded by its own name.
require "auth/sanitizer"

module OAuth2
  AUTH_SANITIZER = Auth::Sanitizer
end
