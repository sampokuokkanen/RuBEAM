# Marshal for Corundum: values dump as BEAM terms (Corundum.Native.Marshal).
# Data round-trips within Corundum, not to or from CRuby.
module Marshal
  MAJOR_VERSION = 4
  MINOR_VERSION = 8

  def self.dump(value, io = nil, _limit = -1)
    data = __native__(:Marshal, :dump, value)
    return data unless io
    io.write(data)
    io
  end

  def self.load(source, _proc = nil, freeze: false)
    source = source.read if source.respond_to?(:read)
    __native__(:Marshal, :load, source)
  end

  class << self
    alias_method :restore, :load
  end
end
