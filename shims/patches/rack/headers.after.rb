# gem: rack 3
# RuBEAM: a header's name is looked up in a list of a hundred known ones each time one is read or set. In ASCII, which
# a name is, that list gives what downcasing does: done in one call (16 a request).
module Rack
  class Headers
    def []=(key, value)
      super(__native__(:Keys, :lower, key) || KNOWN_HEADERS[key] || key.downcase.freeze, value)
    end
    alias store []=

    private

    def downcase_key(key)
      __native__(:Keys, :lower, key) || (key.is_a?(String) ? KNOWN_HEADERS[key] || key.downcase : key)
    end
  end
end
