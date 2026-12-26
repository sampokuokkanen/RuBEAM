# pack("M") and unpack("M"), and a pattern made of raw bytes (the mail gem's)
texts = ["Hej då", "a=b\n", "end \nx", "tab\t\n\n", "", "x" * 200, "å" * 40, "a\r\nb", "\x00\x7f~"]
texts.each do |s|
  q = [s].pack("M")
  p q, q.unpack1("M").force_encoding("UTF-8") == s
end
p ["hello world"].pack("M5"), [12].pack("M")
p "a=\nb=3Dc=\r\nd=e9".unpack("M"), "bad=zz tail=41".unpack1("M"), "cut=".unpack1("M"), "cut=4".unpack1("M")

control = "\x00-\x1f\x7f-\xff".dup.force_encoding(Encoding::BINARY)
unsafe = /[#{Regexp.quote "()<>[]:;@\\,.\""}#{control}]/n
p unsafe.match?("Bob"), unsafe.match?("a@b"), unsafe.match?("a\x01"), unsafe.match?("å日".b)
p "a,b" =~ unsafe, "日".b.gsub(unsafe) { |c| "%02X" % c.ord }

# without /n it's a pattern in another encoding, which UTF-8 text can't be matched with
other = Regexp.new("れ".encode("euc-jp"))
begin
  "あれ".gsub(other) { "x" }
rescue Encoding::CompatibilityError => e
  p e.class
end
p "abc".match?(other)
