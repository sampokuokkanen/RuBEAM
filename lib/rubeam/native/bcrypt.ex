defmodule RuBEAM.Native.BCrypt do
  @moduledoc """
  The bcrypt gem's C extension, for shims/bcrypt_ext.rb, on bcrypt_elixir's NIF.
  A hash is computed on a dirty scheduler, so requests run on beside it.
  """

  alias RuBEAM.RubyError

  @build Mix.Project.build_path()
  @so Path.join([@build, "lib", "bcrypt_elixir", "priv", "bcrypt_nif.so"])
  @beam Path.join([@build, "lib", "bcrypt_elixir", "ebin", "Elixir.Bcrypt.Base.beam"])
  @external_resource @so
  @external_resource @beam
  @so_bin File.read!(@so)
  @beam_bin File.read!(@beam)

  defp nif!, do: RuBEAM.Native.Carried.load!(:bcrypt_elixir, Bcrypt.Base, "bcrypt_nif.so", @so_bin, @beam_bin)

  @doc "`$2a$12$` and the 16 random bytes in bcrypt's base 64"
  def salt("$2" <> <<minor, "$">>, cost, random) when minor in ~c"aby" and byte_size(random) == 16 and cost in 4..31 do
    nif!()
    <<head::binary-size(2), _, rest::binary>> = Bcrypt.Base.gensalt_nif(random, cost, ?b)
    head <> <<minor>> <> rest
  end

  def salt(_prefix, _cost, _random), do: nil

  @doc "The secret's hash with a salt, or with the one a hash starts with; nil when it isn't one"
  def crypt(secret, salt) when is_binary(secret) and is_binary(salt) do
    if String.contains?(secret, <<0>>) or String.contains?(salt, <<0>>), do: RubyError.raise!("ArgumentError", "string contains null byte")

    case salt do
      "$2x$" <> _ ->
        RubyError.raise!("NotImplementedError", "bcrypt's $2x$ hashes (made by a crypt_blowfish before 2011, with its bug) can't be checked under RuBEAM: have the password set again")

      # ($2y$ is $2b$'s name in PHP and crypt_blowfish)
      <<"$2", minor, "$", setting::binary-size(25), _::binary>> when minor in ~c"aby" ->
        hash(secret, minor, setting)

      _ ->
        nil
    end
  end

  def crypt(_secret, _salt), do: nil

  defp hash(secret, minor, setting) do
    nif!()
    <<"$2b", rest::binary>> = Bcrypt.Base.hash_nif(:binary.bin_to_list(secret), :binary.bin_to_list("$2b$" <> setting))
    <<"$2", minor>> <> rest
  rescue
    # (a cost or a salt that isn't one)
    ArgumentError -> nil
  end
end
