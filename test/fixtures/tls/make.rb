# Makes the certificates of certs.rb, with CRuby: ruby make.rb <a folder>. A CA; a server's, a client's
# and one that has ended, signed by it; one that signed itself; a chain of three; one signed by a
# certificate that is no CA; one of another CA with the first one's name; one with its name in CN only.
# Then what isn't fit: trusted ones that may not sign others and what they signed, one for clients that
# signed itself, keys that are too short, a CA that has ended, one limited to other names, one that allows none
# below it, one for any purpose, one between that's only for clients, a signature with SHA-1; and a subject of
# many kinds of names.
require "openssl"
def cert(cn, key, issuer = nil, issuer_key = key, ca: false, san: nil, from: Time.utc(2020), to: Time.utc(2120), serial: 1, eku: nil, ku: nil, name: nil, bc: nil, extra: [], digest: "SHA256")
  c = OpenSSL::X509::Certificate.new
  c.version = 2; c.serial = serial; c.not_before = from; c.not_after = to
  c.subject = name || OpenSSL::X509::Name.parse("/O=RuBEAM tests/CN=#{cn}")
  c.issuer = issuer ? issuer.subject : c.subject
  c.public_key = key
  e = OpenSSL::X509::ExtensionFactory.new(issuer || c, c)
  c.add_extension(e.create_extension("basicConstraints", bc || ca && "CA:TRUE" || "CA:FALSE", true))
  c.add_extension(e.create_extension("keyUsage", ku || ca && "keyCertSign,cRLSign" || "digitalSignature", true))
  c.add_extension(e.create_extension("subjectKeyIdentifier", "hash"))
  c.add_extension(e.create_extension("subjectAltName", san)) if san
  c.add_extension(e.create_extension("extendedKeyUsage", eku.delete_suffix(",critical"), eku.end_with?("critical"))) if eku
  extra.each { |x| c.add_extension(e.create_extension(*x)) }
  c.sign(issuer_key, digest)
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
{ no_ca: {}, no_sign_ca: { ca: true, ku: "digitalSignature" }, client_ca: { ca: true, eku: "clientAuth" }, old_ca: { ca: true, to: Time.utc(2021) },
  limited_ca: { ca: true, extra: [["nameConstraints", "permitted;DNS:example.com", true]] }, any_ca: { ca: true, eku: "anyExtendedKeyUsage" },
  odd_ca: { ca: true, extra: [["1.2.3.4", "DER:0500", true]] }, short_ca: { ca: true } }.each do |n, o|
  ik = n == :short_ca ? OpenSSL::PKey::EC.generate("prime192v1") : ec.call; i = cert(n.to_s, ik, **o); out[n] = i.to_pem
  k = ec.call; out[:"under_#{n}"] = cert("localhost", k, i, ik, san: "DNS:localhost").to_pem; out[:"under_#{n}_key"] = k.private_to_pem
end
k = ec.call; out[:self_client] = cert("localhost", k, san: "DNS:localhost", eku: "clientAuth").to_pem; out[:self_client_key] = k.private_to_pem
r = OpenSSL::PKey::RSA.new(1024); out[:short] = cert("localhost", r, ca, cak, san: "DNS:localhost").to_pem; out[:short_key] = r.private_to_pem
ik = ec.call; i = cert("last CA", ik, ca: true, bc: "CA:TRUE,pathlen:0"); out[:last_ca] = i.to_pem
{ below: {}, below_clients: { eku: "clientAuth,critical" } }.each do |n, o|
  up, upk = n == :below ? [i, ik] : [ca, cak]
  mk = ec.call; m = cert(n.to_s, mk, up, upk, ca: true, **o); out[n] = m.to_pem
  k = ec.call; out[:"under_#{n}"] = cert("localhost", k, m, mk, san: "DNS:localhost").to_pem; out[:"under_#{n}_key"] = k.private_to_pem
end
rk = OpenSSL::PKey::RSA.new(2048); i = cert("RSA CA", rk, ca: true); out[:rsa_ca] = i.to_pem
k = ec.call; out[:sha1] = cert("localhost", k, i, rk, san: "DNS:localhost", digest: "SHA1").to_pem; out[:sha1_key] = k.private_to_pem
n = OpenSSL::X509::Name.new([["C", "FI"], ["postalCode", "00100"], ["jurisdictionC", "FI"], ["O", "\u00c5, \"b\"", 12], ["CN", "\u00e9".encode("UTF-16BE").b, 30], ["emailAddress", "a@b"], ["dnQualifier", "q"]])
out[:names] = cert("x", ec.call, ca, cak, name: n).to_pem
out.each { |n, t| File.write(File.join(ARGV[0], "#{n}.txt"), t) }
