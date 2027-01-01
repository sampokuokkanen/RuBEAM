# frozen_string_literal: true

require "concurrent/map"

class Pagy
  module I18n
    # `locales[locale] = …` changes what this method returns: a Hash would be a copy, and each
    # translation would read its file again
    def locales
      @locales ||= Concurrent::Map.new
    end
  end
end
