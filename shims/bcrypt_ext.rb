# The bcrypt gem's C extension. The Erlang VM has no bcrypt, so hashing raises:
# an application that loads the gem runs until it checks or sets a password.
module BCrypt
  class Engine
    def self.__bc_salt(prefix, cost, input) = raise(NotImplementedError, "bcrypt isn't supported under Corundum yet: passwords can't be hashed or checked")
    def self.__bc_crypt(secret, salt) = raise(NotImplementedError, "bcrypt isn't supported under Corundum yet: passwords can't be hashed or checked")
  end
end
