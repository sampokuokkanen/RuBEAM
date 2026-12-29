# Makes the certificates of certs.rb, with CRuby: ruby make.rb <a folder>. A CA; a server's, a client's
# and one that has ended, signed by it; one that signed itself; a chain of three; one signed by a
# certificate that is no CA; one of another CA with the first one's name; one with its name in CN only.
require "openssl"
def cert(cn, key, issuer = nil, issuer_key = key, ca: false, san: nil, from: Time.utc(2020), to: Time.utc(2120), serial: 1)
  c = OpenSSL::X509::Certificate.new
  c.version = 2; c.serial = serial; c.not_before = from; c.not_after = to
  c.subject = OpenSSL::X509::Name.parse("/O=RuBEAM tests/CN=#{cn}")
  c.issuer = issuer ? issuer.subject : c.subject
  c.public_key = key
  e = OpenSSL::X509::ExtensionFactory.new(issuer || c, c)
  c.add_extension(e.create_extension("basicConstraints", ca ? "CA:TRUE" : "CA:FALSE", true))
  c.add_extension(e.create_extension("keyUsage", ca ? "keyCertSign,cRLSign" : "digitalSignature", true))
  c.add_extension(e.create_extension("subjectKeyIdentifier", "hash"))
  c.add_extension(e.create_extension("subjectAltName", san)) if san
  c.sign(issuer_key, "SHA256")
end
ec = -> { OpenSSL::PKey::EC.generate("prime256v1") }
cak = ec.call; ca = cert("Test CA", cak, ca: true)
out = { ca: ca.to_pem }
{ server: ["localhost", { san: "DNS:localhost,DNS:*.example.test,IP:127.0.0.1" }], client: ["a client", {}], ended: ["localhost", { san: "DNS:localhost", to: Time.utc(2021) }] }.each_with_index do |(n, (cn, o)), i|
  k = ec.call; out[n] = cert(cn, k, ca, cak, serial: i + 2, **o).to_pem; out[:"#{n}_key"] = k.private_to_pem
end
k = ec.call; out[:self_signed] = cert("localhost", k, san: "DNS:localhost").to_pem; out[:self_signed_key] = k.private_to_pem
r = OpenSSL::PKey::RSA.new(2048); out[:rsa] = cert("localhost", r, ca, cak, san: "DNS:localhost", serial: 9).to_pem; out[:rsa_key] = r.to_pem
k2 = ec.call; ca2 = cert("Test CA", k2, ca: true); k = ec.call; out[:other] = cert("localhost", k, ca2, k2, san: "DNS:localhost", serial: 2).to_pem; out[:other_key] = k.private_to_pem
mk = ec.call; middle = cert("Middle", mk, ca, cak, ca: true, serial: 20); out[:middle] = middle.to_pem
k = ec.call; out[:leaf] = cert("localhost", k, middle, mk, san: "DNS:localhost", serial: 21).to_pem; out[:leaf_key] = k.private_to_pem
cl = OpenSSL::X509::Certificate.new(out[:client]); clk = OpenSSL::PKey.read(out[:client_key])
k = ec.call; out[:forged] = cert("localhost", k, cl, clk, san: "DNS:localhost", serial: 22).to_pem; out[:forged_key] = k.private_to_pem
k = ec.call; out[:cn_only] = cert("localhost", k, ca, cak, serial: 30).to_pem; out[:cn_only_key] = k.private_to_pem
out.each { |n, t| File.write(File.join(ARGV[0], "#{n}.txt"), t) }
