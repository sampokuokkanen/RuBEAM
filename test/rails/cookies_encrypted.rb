# Encrypted cookies and messages: a cookie jar's encryptor is kept between requests, and a message in a GCM cipher is
# sealed and opened in one call. Other ciphers, settings that change, rotations and messages that were changed go Rails' way.
require "action_controller"
require "action_dispatch/middleware/cookies"
require "active_support/key_generator"
require "active_support/message_encryptor"
require "active_support/messages/rotation_configuration"

module Rails
  class Railtie; end
end

def tried
  yield
rescue => e
  "#{e.class}"
end

KEY = "k" * 32
def encryptor(**o) = ActiveSupport::MessageEncryptor.new(KEY, **o)
def changed(message, at) = message.dup.tap { |m| m[at] = m[at] == "A" ? "B" : "A" }

gcm = encryptor(cipher: "aes-256-gcm", serializer: JSON)
data = { "a" => [1, nil, "ä ö"], "b" => "x" * 100 }
m = gcm.encrypt_and_sign(data)
p gcm.decrypt_and_verify(m) == data, m.split("--").map(&:size), m == gcm.encrypt_and_sign(data)
# written by CRuby
p gcm.decrypt_and_verify("hYjdxDXHFXTBPZBejpy+QQ==--2cgg2ryRxgGkfqru--h+WMnasijaHMfCQMjqqjyQ==")
parts = m.split("--")
p [0, parts[0].size + 2, m.size - 5].map { |i| tried { gcm.decrypt_and_verify(changed(m, i)) } }
p ["", "--", "a--b", "a--b--c", parts[0, 2].join("--"), (parts + ["AA=="]).join("--"), parts.join("-"), "é--b--c", " #{m}", nil].map { |x| tried { gcm.decrypt_and_verify(x) } }
p tried { gcm.decrypt_and_verify([parts[0], parts[1], parts[2][0, 8]].join("--")) }
p tried { ActiveSupport::MessageEncryptor.new("z" * 32, cipher: "aes-256-gcm", serializer: JSON).decrypt_and_verify(m) }
p gcm.decrypt_and_verify(gcm.encrypt_and_sign("")), gcm.decrypt_and_verify(gcm.encrypt_and_sign(nil))
# a purpose, an expiry, url safe, other ciphers
mine = gcm.encrypt_and_sign("secret", purpose: :login, expires_at: Time.utc(2999))
p gcm.decrypt_and_verify(mine, purpose: :login), tried { gcm.decrypt_and_verify(mine, purpose: :other) }, tried { gcm.decrypt_and_verify(mine) }
p tried { gcm.decrypt_and_verify(gcm.encrypt_and_sign("old", expires_at: Time.utc(2001))) }
url = encryptor(cipher: "aes-256-gcm", serializer: JSON, url_safe: true)
p url.decrypt_and_verify(url.encrypt_and_sign(data)) == data, url.encrypt_and_sign(data).match?(/\A[\w\-]+\z/)
cbc = encryptor(cipher: "aes-256-cbc", serializer: JSON)
p cbc.decrypt_and_verify(cbc.encrypt_and_sign(data)) == data, tried { gcm.decrypt_and_verify(cbc.encrypt_and_sign(data)) }, tried { cbc.decrypt_and_verify(m) }
small = ActiveSupport::MessageEncryptor.new("k" * 16, cipher: "aes-128-gcm", serializer: JSON)
p small.decrypt_and_verify(small.encrypt_and_sign(data)) == data
p tried { ActiveSupport::MessageEncryptor.new("short", cipher: "aes-256-gcm").encrypt_and_sign("x") }
both = encryptor(cipher: "aes-256-gcm", serializer: JSON)
both.rotate("z" * 32, cipher: "aes-256-gcm", serializer: JSON)
p both.decrypt_and_verify(ActiveSupport::MessageEncryptor.new("z" * 32, cipher: "aes-256-gcm", serializer: JSON).encrypt_and_sign("old key")), both.decrypt_and_verify(m) == data

# jars: each request makes one, of its own settings; the key generator is the application's
GENERATORS = %w[1 2].to_h do |digit|
  [digit * 64, ActiveSupport::CachingKeyGenerator.new(ActiveSupport::KeyGenerator.new(digit * 64, iterations: 10))]
end
def env(secret, **o)
  { "HTTP_HOST" => "example.com", "rack.input" => StringIO.new, "REQUEST_METHOD" => "GET",
    "action_dispatch.key_generator" => GENERATORS.fetch(secret),
    "action_dispatch.secret_key_base" => secret, "action_dispatch.cookies_serializer" => :json,
    "action_dispatch.signed_cookie_salt" => "signed", "action_dispatch.encrypted_cookie_salt" => "encrypted",
    "action_dispatch.encrypted_signed_cookie_salt" => "signed encrypted", "action_dispatch.authenticated_encrypted_cookie_salt" => "authenticated",
    "action_dispatch.use_authenticated_cookie_encryption" => true,
    "action_dispatch.cookies_rotations" => ActiveSupport::Messages::RotationConfiguration.new }.merge(o.transform_keys { "action_dispatch.#{_1}" })
end
def written(env)
  jar = ActionDispatch::Request.new(env).cookie_jar
  jar.encrypted[:s] = { value: { "id" => 7 } }
  jar.signed[:t] = "signed"
  [jar[:s], jar[:t]]
end
def read(env, s, t = nil)
  jar = ActionDispatch::Request.new(env.merge("HTTP_COOKIE" => "s=#{CGI.escape(s)}; t=#{CGI.escape(t.to_s)}")).cookie_jar
  [jar.encrypted[:s], jar.signed[:t]]
end
one = "1" * 64
two = "2" * 64
2.times do
  a, sa = written(env(one))
  b, sb = written(env(two))
  p read(env(one), a, sa), read(env(two), b, sb), read(env(one), b, sb), read(env(two), a, sa), read(env(one), changed(a, 3)), read(env(one), "")
  p read(env(one, authenticated_encrypted_cookie_salt: "other"), a), read(env(one), a)
  c, = written(env(one, use_authenticated_cookie_encryption: false))
  p c.split("--").size, read(env(one, use_authenticated_cookie_encryption: false), c), read(env(one, encrypted_cookie_cipher: "aes-128-gcm"), a)
  # Rails' upgrade from one cipher to the other, and the app's own rotations
  turned = ActiveSupport::Messages::RotationConfiguration.new
  turned.rotate :encrypted, ActiveSupport::KeyGenerator.new(two, iterations: 10).generate_key("authenticated", 32), cipher: "aes-256-gcm"
  # (one that had to be turned is written anew)
  [a, b].each do |s|
    jar = ActionDispatch::Request.new(env(one, cookies_rotations: turned).merge("HTTP_COOKIE" => "s=#{CGI.escape(s)}")).cookie_jar
    p jar.encrypted[:s], jar.instance_variable_get(:@set_cookies).keys
  end
  p read(env(one, cookies_rotations: turned), b), read(env(one, cookies_rotations: turned), a), read(env(one), b)
end
# The last character before the padding holds bits that say nothing: a message spelled with others isn't the same message
def respelled(s) = s.sub(/([A-Za-z0-9+\/])==\z/) { "#{[$1.ord + 1].pack("c")}==" }
a, = written(env(one))
p read(env(one), a), respelled(a) == a, read(env(one), respelled(a))
p Thread.new { read(env(one), written(env(one))[0]) }.value
