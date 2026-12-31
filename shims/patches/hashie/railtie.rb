# frozen_string_literal: true

# RuBEAM: the gem requires and includes Mash's `except` in an initializer, when the program is compiled
# already: here, as the file loads. (It's for Rails 6 and later, which RuBEAM's is)
require "rails/railtie"
require "hashie/mash"
require "hashie/extensions/active_support/core_ext/hash"

module Hashie
  class Railtie < Rails::Railtie
    # Set the Hashie.logger to use Rails.logger when used with rails.
    initializer "hashie.configure_logger", after: "initialize_logger" do
      Hashie.logger = Rails.logger
    end
  end
end

Hashie::Mash.include(Hashie::Extensions::ActiveSupport::CoreExt::Hash)
