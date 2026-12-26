# The bcrypt gem's C extension: RuBEAM.Native.BCrypt
module BCrypt
  class Engine
    def self.__bc_salt(prefix, cost, input) = __native__(:BCrypt, :salt, prefix, cost, input)
    def self.__bc_crypt(secret, salt) = __native__(:BCrypt, :crypt, secret, salt)
  end
end
