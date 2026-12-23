# Reads of a large constant Hash go through its map: the same answers as a scan,
# also after the constant is changed, and for another hash in the same place.
TYPES = (1..40).to_h { |i| [".e#{i}", "type/#{i}"] }

class Lookup
  def kind(ext, fallback = "none") = TYPES.fetch(ext.to_s.downcase, fallback)
  def strict(ext) = TYPES.fetch(ext)
  def bracket(ext) = TYPES[ext]
  def known?(ext) = [TYPES.key?(ext), TYPES.include?(ext), TYPES.member?(ext), TYPES.has_key?(ext)]
  def other(ext)
    h = TYPES
    h = { ".e1" => "mine" } if ext == "swap"
    [h[".e1"], h.fetch(".e1")]
  end
end

l = Lookup.new
p l.kind(".E7"), l.kind(".zz"), l.kind(".zz", nil)
p l.bracket(".e40"), l.bracket(".e41")
p l.known?(".e3"), l.known?(".nope")
begin
  l.strict(".missing")
rescue KeyError => e
  p e.message
end
p l.other("keep"), l.other("swap")
TYPES.merge!(".e41" => "type/new", ".e1" => "type/one")
p l.kind(".e41"), l.bracket(".e1"), l.known?(".e41")
