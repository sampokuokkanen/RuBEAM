# `require "etc"` for Corundum (a C extension in CRuby): what gems ask of it.
# minitest and rake size their thread pools by Etc.nprocessors.
module Etc
  def self.nprocessors = __native__(:Thread, :nprocessors)
  def self.getlogin = ENV["USER"] || ENV["LOGNAME"]
  def self.systmpdir = "/tmp"
end
