# unpack("m") skips what isn't base64, "m0" doesn't
["YQ==", "YQ==YQ==", "YWJj=", "Y", "=YWI=", "YW\nI=!YWJj", "a", "YWJjZA", "YWJj\nZGVm\n", ""].each do |s|
  strict = begin
    s.unpack1("m0")
  rescue ArgumentError => e
    e.message
  end
  p [s, s.unpack1("m").b, strict]
end
