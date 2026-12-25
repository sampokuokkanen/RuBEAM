# Bundler for RuBEAM: a require finds the gems Gemfile.lock names while
# compiling (RuBEAM.Gemfile), and Bundler.require is replaced by what the
# Gemfile's gems require (RuBEAM.Loader), so nothing is left to set up.
module Bundler
  def self.setup(*groups) = nil
end
