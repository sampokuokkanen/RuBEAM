# Corundum: ActiveRecord's railtie includes this in ActionController::Base
# from a load hook inside an initializer, at boot. A class's ancestors are
# fixed when the program is compiled; a load hook at the top of a file is made
# part of the class it names (see Corundum.Lower, load_hooks), and the
# initializer's include then finds the module there and changes nothing.
ActiveSupport.on_load(:action_controller) do
  include ActiveRecord::Railties::ControllerRuntime
end
