# RuBEAM: these take KeyStore's `disable_warnings` as they're defined, which can be before key_store.rb has run
# here (an autoloaded file is placed where it's declared). Said for each instead.
module OmniAuth
  class AuthHash
    disable_warnings

    class InfoHash
      disable_warnings
    end
  end
end
