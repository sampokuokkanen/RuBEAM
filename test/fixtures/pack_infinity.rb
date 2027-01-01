def t
  yield
rescue => e
  "#{e.class} #{e.message}"
end
[Float::INFINITY, -Float::INFINITY, Float::NAN, 1.5, 1e300, -0.0].each do |v|
  p t { [v].pack("g").unpack1("H*") }, t { [v].pack("E").unpack1("H*") }, t { [v].pack("G").unpack1("G") }, t { [v].pack("e").unpack1("e") }
end
p ["7f800000"].pack("H*").unpack1("g"), ["ff800000"].pack("H*").unpack1("g"), ["7fc00000"].pack("H*").unpack1("g").nan?, ["7ff0000000000000"].pack("H*").unpack1("G")
p t { ["x"].pack("g") }, t { [nil].pack("G") }, "\x00\x00".unpack("g"), ["7ff00001"].pack("H*").unpack1("g").nan?
p [1e300, -1e39, 3.4028234e38, 10**400].pack("g*").unpack1("H*"), [Rational(1, 4), 3, -10**400].pack("eEG").unpack1("H*")
p [3.4028235e38, 3.4028234e38].pack("g2").unpack("g2").map(&:infinite?), [2**1024 - 1].pack("G").unpack1("G")
