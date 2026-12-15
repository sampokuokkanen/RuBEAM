# ZRuby's encoding rules (expected values from zruby/src/encoding.zig tests)
sjis = "aあ亜".encode("Windows-31J")
back = sjis.encode("UTF-8", "Windows-31J")
p sjis.bytes, sjis.encoding, back, back.encoding
begin
  "\x82\x20".b.encode("UTF-8", "Shift_JIS")
rescue => e
  p e.message
end
p "あ".encode("ISO-8859-1", undef: :replace)
s2 = "あ".encode("Shift_JIS")
begin
  s2.encode("EUC-JP", "Shift_JIS")
rescue => e
  p [e.class, e.message]
end
begin
  s2.encode("UTF-8")
rescue => e
  p e.class
end
s = s2
s.encode!("UTF-8", "Shift_JIS")
p s, "abc".b.encode("UTF-8").encoding
begin
  "a".force_encoding("Shift_JIS")
rescue => e
  p [e.class, e.message]
end
p "a".force_encoding("US-ASCII").encoding, Encoding::US_ASCII == Encoding::UTF_8
