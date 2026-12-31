# frozen_string_literal: true

# Replaces pagy's autoloads: the rule is found by a name from the locale's file, which a compiled
# program can't see
require_relative 'p11n/arabic'
require_relative 'p11n/east_slavic'
require_relative 'p11n/one_other'
require_relative 'p11n/one_upto_two_other'
require_relative 'p11n/other'
require_relative 'p11n/polish'
require_relative 'p11n/romanian'
require_relative 'p11n/west_slavic'
