# The bcrypt gem's C extension, called as the gem's Ruby does: what CRuby hashes
# is checked here, and the other way round (bcrypt_engine.out is CRuby's)
require "bcrypt_ext"

def crypt(secret, salt) = BCrypt::Engine.send(:__bc_crypt, secret, salt)
def salt(cost, random, prefix = "$2a$") = BCrypt::Engine.send(:__bc_salt, prefix, cost, random)

puts salt(4, "0123456789abcdef"), salt(12, "\x00\xFF".b * 8), salt(10, "0123456789abcdef", "$2b$")

setting = salt(4, "0123456789abcdef")
["secret", "", "パスワード", "\xFF\xFE".b, "a" * 71, "a" * 72, "a" * 72 + "b"].each { |secret| puts crypt(secret, setting) }

# with a whole hash for its salt, as when a password is checked
hash = crypt("secret", setting)
p crypt("secret", hash) == hash, crypt("Secret", hash) == hash

%w[2b 2y].each { |v| puts crypt("secret", setting.sub("2a", v)) }
p crypt("secret", "$2a$03$" + setting[7..]), crypt("secret", "$1$nothing"), crypt("secret", "$2a$04$short"), crypt(nil, setting)

begin
  crypt("a\0b", setting)
rescue ArgumentError => e
  puts e.message
end
