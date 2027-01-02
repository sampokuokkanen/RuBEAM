# RuBEAM: a message in a GCM cipher is sealed, and opened, in one native call, where Rails makes a cipher object and
# a list of parts. What isn't such a message, or was changed, goes Rails' way, which raises
module ActiveSupport
  class MessageEncryptor
    private
      alias_method :__rails_encrypt, :encrypt
      alias_method :__rails_decrypt, :decrypt

      def encrypt(data)
        sealed = __native__(:Digest, :seal, @cipher, @secret, data) if @aead_mode && !@url_safe && data.instance_of?(String) && @cipher.instance_of?(String) && @secret.instance_of?(String)
        sealed || __rails_encrypt(data)
      end

      def decrypt(message)
        text = __native__(:Digest, :unseal, @cipher, @secret, message) if @aead_mode && !@url_safe && message.instance_of?(String) && @cipher.instance_of?(String) && @secret.instance_of?(String)
        text || __rails_decrypt(message)
      end
  end
end
