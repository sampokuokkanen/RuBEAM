# a setter reached through readers, where another class's setter of the name
# changes only its argument: the object it changed is stored back all the same
class Opts < Hash
  def method_missing(n, *args)
    if n.end_with?("=")
      self[n[0..-2].to_sym] = args.first
    else
      self[n]
    end
  end
  def respond_to_missing?(*) = true
end
class Settings
  attr_accessor :jobs
  def initialize = @jobs = Opts.new
end
# (a setter that changes only what it's given)
module Adapter
  def self.adapter=(list)
    list << :seen
  end
end
class Plain
  attr_accessor :adapter
end
class Site
  attr_accessor :settings, :plain
  def initialize
    @settings = Settings.new
    @plain = Plain.new
  end
end
names = [:a]
Adapter.adapter = names
p names
s = Site.new
s.settings.jobs.adapter = [:inline]
s.settings.jobs.other = :o
s.plain.adapter = [1]
p s.settings.jobs, s.plain.adapter
