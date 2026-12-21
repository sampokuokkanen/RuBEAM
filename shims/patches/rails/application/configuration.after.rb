# Corundum: `config.session_store :cookie_store` finds its class by a name made
# at run time (ActionDispatch::Session.resolve_store), and every file is loaded
# when the program is compiled: the stores that need no other gem are loaded
# here (memcached's needs dalli; a require of it raises).
require "action_dispatch/middleware/session/cookie_store"
require "action_dispatch/middleware/session/cache_store"
