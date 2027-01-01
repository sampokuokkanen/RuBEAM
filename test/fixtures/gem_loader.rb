# A gem that loads its own files with Zeitwerk::Loader.for_gem: each constant is in the
# file its name says, but for those with a name of their own (HTMLPage) and those ignored

# (a constant of the program's own with the last name of one of the gem's)
module Dispatching; end

require_relative "gem_loader/lib/shelf_gem"

p ShelfGem::DEFAULT.size, ShelfGem.page, ShelfGem::VERSION
p ShelfGem::Execution.new.attributes, ShelfGem::Scheduled.new.attributes
p ShelfGem::Scheduled.go_twice, ShelfGem::Scheduled.include?(ShelfGem::Execution::Dispatching)
p defined?(ShelfGem::Ignored)

# a loader kept in a constant
require_relative "gem_loader/crate/crate_gem"
p CrateGem.lid
p CrateGem::Slats, CrateGem::Slats.class

# one set up in the gem's module
require_relative "gem_loader/inner/inner_gem"
p InnerGem.part
