# RuBEAM: ap_minimizer's settings only. What the gem does is for CRuby: it rewrites source as it's loaded,
# with Prism, to save calls and methods there. A program compiled here has neither to save.
# frozen_string_literal: true

require "action_controller"
require "ap_minimizer/version"

module ApMinimizer
  if defined?(::Rails::Railtie)
    class Railtie < ::Rails::Railtie
      config.ap_minimizer = ActiveSupport::OrderedOptions.new
    end
  end
end
