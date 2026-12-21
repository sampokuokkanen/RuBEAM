# Corundum: a store is found by a require of a name made at run time
# (`require "active_support/cache/#{store}"` in retrieve_store_class), and
# every file is loaded when the program is compiled. The stores that need no
# server are loaded here, so that require finds them loaded; memcached's and
# Redis's need their client gems, and a require of them raises.
require "active_support/cache/file_store"
require "active_support/cache/memory_store"
require "active_support/cache/null_store"
