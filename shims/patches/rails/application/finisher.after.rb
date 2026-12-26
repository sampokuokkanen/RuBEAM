# RuBEAM: Rails' own controllers, which its routes name by a string
# ("rails/health#show") and its autoload finds the first time one is asked for.
# (Not Rails::InfoController, development's /rails/info pages: Rails::Info reads
# the application's settings as its file loads.)
require "rails/health_controller"
require "rails/pwa_controller"
require "rails/welcome_controller"
require "rails/devtools_controller"
