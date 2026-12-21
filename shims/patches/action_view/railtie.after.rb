# Corundum: the "action_view.setup_action_pack" initializer includes
# ActionDispatch::Routing::UrlFor in ActionView::RoutingUrlFor from a load hook,
# at boot. A module's ancestors are fixed when the program is compiled, so it is
# included here, for an application using this railtie; the hook's include then
# finds it there and changes nothing.
require "action_view/routing_url_for"
require "action_dispatch/routing/url_for"

module ActionView
  module RoutingUrlFor
    include ActionDispatch::Routing::UrlFor
  end
end
