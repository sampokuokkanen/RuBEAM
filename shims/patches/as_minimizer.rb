# RuBEAM: as_minimizer's settings only. What the gem does is for CRuby: it rewrites source as it's loaded,
# with Prism, to save calls and methods there. A program compiled here has neither to save.
# frozen_string_literal: true

require "active_support"
require "as_minimizer/version"

module AsMinimizer
  if defined?(::Rails::Railtie)
    class Railtie < ::Rails::Railtie
      config.as_minimizer = ActiveSupport::OrderedOptions.new
    end
  end
end
