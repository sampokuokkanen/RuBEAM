# rubeam: every file is loaded when the program is compiled, so these repositories are there.
# For :yaml, :db or :logger, require its file ("fast_gettext/translation_repository/yaml").
require 'fast_gettext/translation_repository/mo'
require 'fast_gettext/translation_repository/po'
require 'fast_gettext/translation_repository/chain'
require 'fast_gettext/translation_repository/merge'
