# frozen_string_literal: true

# RuBEAM: activesupport 8.1.4.1's core_ext/module/attribute_accessors*.rb (MIT)
# define these macros with module_eval over generated source. RuBEAM
# expands them at compile time instead (RuBEAM.Lower): with symbol arguments
# they become `def self.x` / `def x` over `@@x` (thread_* variants: per
# process). Calls with computed names aren't supported.
