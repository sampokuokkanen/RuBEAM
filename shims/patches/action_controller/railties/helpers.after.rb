# Corundum: ActionController's railtie extends ActionController::Base with this
# from a load hook inside an initializer, at boot. A class's ancestors are fixed
# when the program is compiled; a load hook at the top of a file is made part of
# the class it names (see Corundum.Lower, load_hooks), and the initializer's
# extend then finds the module there and changes nothing.
ActiveSupport.on_load(:action_controller) do
  extend ::ActionController::Railties::Helpers
end
