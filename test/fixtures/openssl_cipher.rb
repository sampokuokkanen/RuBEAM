# AES through OpenSSL::Cipher: the same bytes as OpenSSL's
require "openssl"
def hex(s) = s.unpack1("H*")
def run(name, mode, data, aad: nil, tag: nil, key: nil)
  c = OpenSSL::Cipher.new(name)
  mode == :encrypt ? c.encrypt : c.decrypt
  c.key = key || ("k" * c.key_len)
  c.iv = "i" * c.iv_len
  c.auth_tag = tag if tag
  c.auth_data = aad if aad
  out = data.empty? ? "" : c.update(data)
  out << c.final
  [out, c.authenticated? && mode == :encrypt ? c.auth_tag(16) : nil]
end
%w[aes-128-gcm aes-192-gcm aes-256-gcm aes-128-cbc aes-192-cbc aes-256-cbc].each do |name|
  c = OpenSSL::Cipher.new(name)
  p [c.name, c.key_len, c.iv_len, c.authenticated?]
  aad = c.authenticated? ? "extra" : nil
  ["", "a", "sixteen bytes ok", "héllo " * 9].each do |text|
    enc, tag = run(name, :encrypt, text, aad: aad)
    puts hex(enc), tag && hex(tag)
    dec, _ = run(name, :decrypt, enc, aad: aad, tag: tag)
    p dec.b == text.b
  end
end

def refused
  yield
  puts "accepted"
rescue OpenSSL::Cipher::CipherError
  puts "refused"
rescue ArgumentError => e
  puts "ArgumentError: #{e.message}"
end
enc, tag = run("aes-256-gcm", :encrypt, "secret", aad: "")
refused { run("aes-256-gcm", :decrypt, enc, aad: "", tag: tag) }
refused { run("aes-256-gcm", :decrypt, "X" + enc[1..], aad: "", tag: tag) }
refused { run("aes-256-gcm", :decrypt, enc, aad: "", tag: "0" * 16) }
refused { run("aes-256-gcm", :decrypt, enc, aad: "other", tag: tag) }
refused { run("aes-256-gcm", :decrypt, enc, aad: "", tag: tag, key: "z" * 32) }
refused { run("aes-256-gcm", :encrypt, "x", key: "short") }
enc, = run("aes-256-cbc", :encrypt, "secret")
refused { run("aes-256-cbc", :decrypt, enc[0, 15]) }
refused { run("aes-256-cbc", :decrypt, enc, key: "z" * 32) }
c = OpenSSL::Cipher.new("AES-256-GCM").encrypt
p c.random_iv.bytesize, c.random_key.bytesize, c.random_iv == c.random_iv

h = OpenSSL::HMAC.new("key", "SHA256")
h.update("some ")
h << "data"
p h.hexdigest == OpenSSL::HMAC.hexdigest("SHA256", "key", "some data"), h.to_s
p h.dup.update("!").hexdigest, h.hexdigest, OpenSSL::HMAC.new("key", OpenSSL::Digest.new("SHA1")).update("x").base64digest
