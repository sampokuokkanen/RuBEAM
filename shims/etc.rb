# `require "etc"` for RuBEAM (a C extension in CRuby): what gems ask of it.
# minitest and rake size their thread pools by Etc.nprocessors.
module Etc
  def self.nprocessors = __native__(:Thread, :nprocessors)
  def self.getlogin = ENV["USER"] || ENV["LOGNAME"]
  def self.systmpdir = "/tmp"

  def self.uname
    m = `uname -snrvm`.match(/\A(\S+) (\S+) (\S+) (.*) (\S+)\n?\z/)
    raise SystemCallError, "uname" unless m
    { sysname: m[1], nodename: m[2], release: m[3], version: m[4], machine: m[5] }
  end
end
