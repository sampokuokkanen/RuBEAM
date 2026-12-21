# Corundum: the :load_active_support initializer requires active_support/all
# when the application isn't `config.active_support.bare`, as none is by
# default. Every file is loaded when the program is compiled, so it is loaded
# here; the initializer's require then finds it loaded and does nothing.
require "active_support/all"
