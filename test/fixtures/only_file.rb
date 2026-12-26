# a computed require_relative into a directory with one file
BACKENDS = {"jruby" => "concurrent"}.freeze
require_relative "only_file/stores/#{BACKENDS.fetch("ruby", "mutex")}"
p OnlyStore::NAME
