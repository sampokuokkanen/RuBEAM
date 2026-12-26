# frozen_string_literal: true

# RuBEAM: `autoload :Name` in a module that extends this is a declaration, taken
# when the program is compiled (RuBEAM.Loader), with autoload_under, autoload_at
# and eager_autoload. What's left is `eager_load!`, which Rails calls as it boots
# (config.eager_load_namespaces): every file is loaded already.
module ActiveSupport
  module Autoload
    def eager_load!
    end
  end
end
