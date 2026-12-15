defmodule Corundum.Native.Zlib do
  @moduledoc "Zlib for shims/zlib.rb, on OTP's :zlib."

  def deflate(data, level) do
    z = :zlib.open()

    try do
      :ok = :zlib.deflateInit(z, level(level))
      out = :zlib.deflate(z, data, :finish)
      :zlib.deflateEnd(z)
      IO.iodata_to_binary(out)
    after
      :zlib.close(z)
    end
  end

  def inflate(data) do
    try do
      IO.iodata_to_binary(:zlib.uncompress(data))
    rescue
      ErlangError -> Corundum.RubyError.raise!("Zlib::DataError", "incorrect header check")
    end
  end

  def gzip(data, level) do
    z = :zlib.open()

    try do
      # window bits 31: a gzip wrapper
      :ok = :zlib.deflateInit(z, level(level), :deflated, 31, 8, :default)
      out = :zlib.deflate(z, data, :finish)
      :zlib.deflateEnd(z)
      IO.iodata_to_binary(out)
    after
      :zlib.close(z)
    end
  end

  def gunzip(data) do
    try do
      IO.iodata_to_binary(:zlib.gunzip(data))
    rescue
      ErlangError -> Corundum.RubyError.raise!("Zlib::GzipFile::Error", "not in gzip format")
    end
  end

  def crc32(data, crc), do: :erlang.crc32(crc, data)
  def adler32(data, adler), do: :erlang.adler32(adler, data)

  defp level(nil), do: :default
  defp level(-1), do: :default
  defp level(n) when is_integer(n) and n in 0..9, do: n
  defp level(_), do: :default
end
