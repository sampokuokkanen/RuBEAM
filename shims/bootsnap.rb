# bootsnap for RuBEAM: nothing. It keeps CRuby's compiled files and load path between runs; a
# program compiled by RuBEAM is kept whole.
module Bootsnap
  def self.setup(**) = nil
  def self.default_setup = nil
  def self.instrumentation=(_)
  end
  def self.logger=(_)
  end
  def self.log! = nil
end
