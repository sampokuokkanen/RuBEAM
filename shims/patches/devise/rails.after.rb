# RuBEAM: the engine's initializers include these by a name computed as the program starts
# (`include scope::UrlHelpers`), when classes are compiled already: in the classes' bodies here
ActiveSupport.on_load(:action_controller) do
  include Devise::Controllers::Helpers
  include Devise::Controllers::UrlHelpers
end
ActiveSupport.on_load(:action_view) { include Devise::Controllers::UrlHelpers }

# (in Ruby these come only with a provider set up; without one they're methods nothing calls)
ActionController::Base.include(Devise::OmniAuth::UrlHelpers) if defined?(Devise::OmniAuth::UrlHelpers)
ActionController::API.include(Devise::OmniAuth::UrlHelpers) if defined?(Devise::OmniAuth::UrlHelpers)
ActionView::Base.include(Devise::OmniAuth::UrlHelpers) if defined?(Devise::OmniAuth::UrlHelpers)
