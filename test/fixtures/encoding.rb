raw = "\x82\xb1\x82\xf1\x82\xc9\x82\xbf\x82\xcd\x81A\x90\xa2\x8aE abc \xb1\xb2\xb3".b
s = raw.encode("UTF-8", "Shift_JIS")
puts s, s.length, s.encoding, s.valid_encoding?
begin
  s.encode("UTF-8", Encoding::Shift_JIS)
rescue => e
  puts "re-encode: #{e.class}"
end
puts s.encoding == Encoding::UTF_8, Encoding::SJIS, Encoding::CP932, Encoding::EUC_JP
back = s.encode("Shift_JIS")
puts back.bytesize, back.bytes == raw.bytes
puts s.encode("EUC-JP").encode("UTF-8", "EUC-JP") == s
puts "①Ⅲ㈱".encode("UTF-8", "UTF-8").encode("Windows-31J").bytes.inspect
puts "été".encode("ISO-8859-1").bytes.inspect
puts "hé".encode("UTF-16LE").bytes.inspect
[["\x82", "Shift_JIS"], ["\xff\x41", "Shift_JIS"], ["\x85\x40", "Shift_JIS"], ["\x80", "US-ASCII"]].each do |bytes, enc|
  begin
    bytes.encode("UTF-8", enc)
  rescue EncodingError => e
    puts "#{e.class}: #{e.message}"
  end
end
puts "\xff\x41\x82\xa0".encode("UTF-8", "Shift_JIS", invalid: :replace)
puts "\x85\x40X".encode("UTF-8", "Shift_JIS", undef: :replace, replace: "?")
begin
  "€ ok".encode("Shift_JIS")
rescue Encoding::UndefinedConversionError => e
  puts e.message
end
puts "€ ok".encode("Shift_JIS", undef: :replace).bytes.inspect
begin
  "x".encode("UTF-8", "KOI8-Z")
rescue Encoding::ConverterNotFoundError => e
  puts e.message
end
