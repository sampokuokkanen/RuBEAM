# frozen_string_literal: true

# Corundum: activesupport 8.1.4.1's core_ext/module/attribute_accessors*.rb (MIT)
# define these macros with module_eval over generated source. Corundum
# expands them at compile time instead (Corundum.Lower): with symbol arguments
# they become `def self.x` / `def x` over `@@x` (thread_* variants: per
# process). Calls with computed names aren't supported.
