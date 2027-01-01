# RuBEAM: rails-minify's settings only, as for the minimizers it loads (see ar_minimizer.rb).
# Its patches of Rails and its logs of queries (`config.rails_minify.sql_profile`) aren't here.
# frozen_string_literal: true

require "rails_minify/version"
require "as_minimizer"
require "ar_minimizer"
begin
  require "ap_minimizer" # optional: gem "actionpack-minimizer"
rescue LoadError => e
  raise unless e.path == "ap_minimizer"
end

module RailsMinify
  if defined?(::Rails::Railtie)
    class Railtie < ::Rails::Railtie
      config.rails_minify = ActiveSupport::OrderedOptions.new
    end
  end
end
