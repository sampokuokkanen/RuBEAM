# Bundler for Corundum: a require finds the gems Gemfile.lock names while
# compiling (Corundum.Gemfile), and Bundler.require is replaced by what the
# Gemfile's gems require (Corundum.Loader), so nothing is left to set up.
module Bundler
  def self.setup(*groups) = nil
end
