require "zeitwerk"
module InnerGem
  LOADER = Zeitwerk::Loader.for_gem
  LOADER.setup
  def self.part = Part.new.x
end
