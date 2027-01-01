class Settings
  OPTIONS = [:timeout, :lookup]
  def self.instance = (@instance ||= new)
  attr_accessor :data
  def initialize; @data = {timeout: 3}; end
  instance_eval(OPTIONS.map do |option|
    o = option.to_s
    <<-EOS
    def #{o}
      instance.data[:#{o}]
    end
    def #{o}=(value)
      instance.data[:#{o}] = value
    end
    EOS
  end.join("\n\n"))
end
p Settings.timeout, Settings.lookup
Settings.lookup = :x
p Settings.lookup, Settings.respond_to?(:timeout), Settings.new.respond_to?(:timeout)
