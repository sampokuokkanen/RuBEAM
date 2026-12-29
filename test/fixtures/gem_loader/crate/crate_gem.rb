require "zeitwerk"
LOADER = Zeitwerk::Loader.for_gem
LOADER.inflector.inflect("json_lid" => "JSONLid")
LOADER.setup

module CrateGem
  def self.lid = JSONLid.new.shut
end
