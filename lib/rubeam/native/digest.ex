defmodule RuBEAM.Native.Digest do
  @moduledoc "Digest / OpenSSL::Digest / OpenSSL::HMAC for shims/digest.rb and shims/openssl.rb, on :crypto."

  @algos %{"md5" => :md5, "sha1" => :sha, "sha224" => :sha224, "sha256" => :sha256, "sha384" => :sha384, "sha512" => :sha512}

  defp algo(name) do
    Map.get(@algos, String.downcase(String.replace(name, "-", ""))) ||
      RuBEAM.RubyError.raise!("RuntimeError", "Unsupported digest algorithm (#{name})")
  end

  def digest(alg, data), do: :crypto.hash(algo(alg), data)
  def hexdigest(alg, data), do: Base.encode16(digest(alg, data), case: :lower)
  def hmac(alg, key, data), do: :crypto.mac(:hmac, algo(alg), key, data)
  def pbkdf2(alg, pass, salt, iter, len), do: :crypto.pbkdf2_hmac(algo(alg), pass, salt, iter, len)
  def length(alg), do: byte_size(digest(alg, ""))
  def block_length(alg) when alg in ["sha384", "sha512"], do: 128
  def block_length(_alg), do: 64
  def secure_compare(a, b), do: :crypto.hash_equals(a, b)

  @ciphers %{
    "aes-128-gcm" => :aes_128_gcm, "aes-192-gcm" => :aes_192_gcm, "aes-256-gcm" => :aes_256_gcm,
    "aes-128-cbc" => :aes_128_cbc, "aes-192-cbc" => :aes_192_cbc, "aes-256-cbc" => :aes_256_cbc
  }

  @doc "[the ciphertext, its tag (nil in CBC mode)]; the key and iv have the cipher's lengths"
  def encrypt(cipher, key, iv, data, aad) do
    if String.ends_with?(cipher, "gcm") do
      {out, tag} = :crypto.crypto_one_time_aead(@ciphers[cipher], key, iv, data, aad, 16, true)
      [out, tag]
    else
      [:crypto.crypto_one_time(@ciphers[cipher], key, iv, data, encrypt: true, padding: :pkcs_padding), nil]
    end
  end

  @doc """
  `text` as MessageEncryptor writes it in a GCM cipher: the ciphertext, the iv and the tag in Base64, `--` between. Nil when
  the key isn't the cipher's (Rails' way has the error).
  """
  def seal(cipher, key, text) do
    if gcm?(cipher, key) do
      iv = :crypto.strong_rand_bytes(12)
      {out, tag} = :crypto.crypto_one_time_aead(@ciphers[cipher], key, iv, text, "", 16, true)
      IO.iodata_to_binary([Base.encode64(out), "--", Base.encode64(iv), "--", Base.encode64(tag)])
    end
  end

  @doc "the text of a sealed message, or nil when it isn't one or its tag is wrong (Rails' way says which)"
  def unseal(cipher, key, sealed) do
    # (an iv of 12 bytes is 16 characters, a tag of 16 is 24)
    size = byte_size(sealed) - 44

    with true <- size >= 0 and gcm?(cipher, key),
         <<out::binary-size(^size), "--", iv::binary-16, "--", tag::binary-24>> <- sealed,
         {:ok, out} <- strict64(out),
         {:ok, <<_::binary-12>> = iv} <- strict64(iv),
         {:ok, <<_::binary-16>> = tag} <- strict64(tag),
         text when is_binary(text) <- :crypto.crypto_one_time_aead(@ciphers[cipher], key, iv, out, "", tag, false) do
      text
    else
      _ -> nil
    end
  end

  # (Base takes bits set after the last byte, which Ruby's strict decoding refuses: a message has one spelling)
  defp strict64(text) do
    with {:ok, bytes} = ok <- Base.decode64(text) do
      n = byte_size(bytes)
      last = binary_part(bytes, n - rem(n, 3), rem(n, 3))
      if last == "" or String.ends_with?(text, Base.encode64(last)), do: ok, else: :error
    end
  end

  defp gcm?(<<"aes-", bits::binary-3, "-gcm">> = cipher, key), do: is_map_key(@ciphers, cipher) and bits == Integer.to_string(byte_size(key) * 8)
  defp gcm?(_, _), do: false

  @doc "the text, or nil when the tag (GCM) or the padding (CBC) is wrong"
  def decrypt(cipher, key, iv, data, aad, tag) do
    if String.ends_with?(cipher, "gcm") do
      case :crypto.crypto_one_time_aead(@ciphers[cipher], key, iv, data, aad, tag, false) do
        :error -> nil
        text -> text
      end
    else
      cbc_decrypt(@ciphers[cipher], key, iv, data)
    end
  end

  # (unpadded here: OTP doesn't report bad padding, it returns less text)
  defp cbc_decrypt(_, _, _, data) when data == "" or rem(byte_size(data), 16) != 0, do: nil

  defp cbc_decrypt(cipher, key, iv, data) do
    text = :crypto.crypto_one_time(cipher, key, iv, data, encrypt: false)
    n = :binary.last(text)
    size = byte_size(text) - n

    if n in 1..16 and binary_part(text, size, n) == :binary.copy(<<n>>, n), do: binary_part(text, 0, size)
  end

  def hex(bin), do: Base.encode16(bin, case: :lower)
  def base64(bin), do: Base.encode64(bin)
  def url_base64(bin, padding?), do: Base.url_encode64(bin, padding: padding?)

  @doc "nil for what isn't valid: the caller says how"
  # (encoded again it has to be the same: Ruby takes no last letter with bits that are left out, `YR==`)
  def decode64(s), do: with({:ok, bin} <- Base.decode64(s), ^s <- Base.encode64(bin), do: bin, else: (_ -> nil))

  # (without its padding, or with all of it)
  def url_decode64(s) do
    padded? = String.ends_with?(s, "=")
    with {:ok, bin} <- Base.url_decode64(s, padding: padded?), ^s <- Base.url_encode64(bin, padding: padded?), do: bin, else: (_ -> nil)
  end

  @doc "two strings of one length, each byte with the other's"
  def xor(a, b) when byte_size(a) == byte_size(b), do: :crypto.exor(a, b)
  def xor(_, _), do: nil
end
