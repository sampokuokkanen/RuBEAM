defmodule Corundum.Native.Digest do
  @moduledoc "Digest / OpenSSL::Digest / OpenSSL::HMAC for shims/digest.rb and shims/openssl.rb, on :crypto."

  @algos %{"md5" => :md5, "sha1" => :sha, "sha224" => :sha224, "sha256" => :sha256, "sha384" => :sha384, "sha512" => :sha512}

  defp algo(name) do
    Map.get(@algos, String.downcase(String.replace(name, "-", ""))) ||
      Corundum.RubyError.raise!("RuntimeError", "Unsupported digest algorithm (#{name})")
  end

  def digest(alg, data), do: :crypto.hash(algo(alg), data)
  def hexdigest(alg, data), do: Base.encode16(digest(alg, data), case: :lower)
  def hmac(alg, key, data), do: :crypto.mac(:hmac, algo(alg), key, data)
  def pbkdf2(alg, pass, salt, iter, len), do: :crypto.pbkdf2_hmac(algo(alg), pass, salt, iter, len)
  def length(alg), do: byte_size(digest(alg, ""))
  def block_length(alg) when alg in ["sha384", "sha512"], do: 128
  def block_length(_alg), do: 64
  def secure_compare(a, b), do: :crypto.hash_equals(a, b)
  def hex(bin), do: Base.encode16(bin, case: :lower)
  def base64(bin), do: Base.encode64(bin)
end
