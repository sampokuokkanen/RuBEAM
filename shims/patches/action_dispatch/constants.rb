# frozen_string_literal: true

# Corundum: Rails' file with the Rack 3 header names only.

require "rack/version"

module ActionDispatch
  module Constants
    # Response Header keys for Rack 2.x and 3.x
    VARY = "vary"
    CONTENT_ENCODING = "content-encoding"
    CONTENT_SECURITY_POLICY = "content-security-policy"
    CONTENT_SECURITY_POLICY_REPORT_ONLY = "content-security-policy-report-only"
    LOCATION = "location"
    FEATURE_POLICY = "feature-policy"
    X_REQUEST_ID = "x-request-id"
    X_CASCADE = "x-cascade"
    SERVER_TIMING = "server-timing"
    STRICT_TRANSPORT_SECURITY = "strict-transport-security"

    if Gem::Version.new(Rack::RELEASE) < Gem::Version.new("3.1")
      UNPROCESSABLE_CONTENT = :unprocessable_entity
    else
      UNPROCESSABLE_CONTENT = :unprocessable_content
    end
  end
end
