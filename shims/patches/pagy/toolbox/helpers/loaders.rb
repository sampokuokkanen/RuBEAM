# frozen_string_literal: true

# Replaces pagy's: there each helper is a stub that requires its file at the first call. A compiled
# program has every file from the start, so the helpers are simply there.

class Pagy
  module HelperLoader; end
  module NumericHelperLoader; end
end

require_relative 'page_url'
require_relative 'data_hash'
require_relative 'headers_hash'
require_relative 'urls_hash'
require_relative 'anchor_tags'
require_relative 'support/series'
require_relative 'support/a_lambda'
require_relative 'input_nav_js'
require_relative 'info_tag'
require_relative 'limit_tag_js'
require_relative 'series_nav'
require_relative 'series_nav_js'
require_relative 'bootstrap/series_nav'
require_relative 'bootstrap/series_nav_js'
require_relative 'bootstrap/input_nav_js'
require_relative 'bulma/series_nav'
require_relative 'bulma/series_nav_js'
require_relative 'bulma/input_nav_js'
