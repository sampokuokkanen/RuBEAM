# RuBEAM: `prepend_view_path` in a class's body (Rails::ApplicationController)
# uses PathRegistry through a method, which the loader can't see: here before
# the class, where Ruby's autoload would load it.
require "action_view/path_registry"
