defmodule RuBEAM.Native.Zlib do
  @moduledoc "Zlib for shims/zlib.rb, on OTP's :zlib."

  def deflate(data, level) do
    z = :zlib.open()

    try do
      :ok = :zlib.deflateInit(z, level(level))
      out = :zlib.deflate(z, bytes(data), :finish)
      :zlib.deflateEnd(z)
      IO.iodata_to_binary(out)
    after
      :zlib.close(z)
    end
  end

  def inflate(data) do
    try do
      IO.iodata_to_binary(:zlib.uncompress(bytes(data)))
    rescue
      ErlangError -> RuBEAM.RubyError.raise!("Zlib::DataError", "incorrect header check")
    end
  end

  def gzip(data, level) do
    z = :zlib.open()

    try do
      # window bits 31: a gzip wrapper
      :ok = :zlib.deflateInit(z, level(level), :deflated, 31, 8, :default)
      out = :zlib.deflate(z, bytes(data), :finish)
      :zlib.deflateEnd(z)
      IO.iodata_to_binary(out)
    after
      :zlib.close(z)
    end
  end

  def gunzip(data) do
    try do
      IO.iodata_to_binary(:zlib.gunzip(bytes(data)))
    rescue
      ErlangError -> RuBEAM.RubyError.raise!("Zlib::GzipFile::Error", "not in gzip format")
    end
  end

  @doc "a stream (raw deflate with negative bits: GzipWriter writes the header and the end itself)"
  def open_deflate(level, bits, memory) do
    z = :zlib.open()
    :ok = :zlib.deflateInit(z, level(level), :deflated, bits, memory, :default)
    z
  end

  def reset_deflate(z), do: (:zlib.deflateReset(z); nil)

  def open_inflate(bits) do
    z = :zlib.open()
    :ok = :zlib.inflateInit(z, bits)
    z
  end

  def reset_inflate(z), do: (:zlib.inflateReset(z); nil)

  # [what came out, whether there's more without more data]
  def inflate_part(z, data) do
    case :zlib.safeInflate(z, bytes(data)) do
      {:continue, out} -> [IO.iodata_to_binary(out), true]
      {:finished, out} -> [IO.iodata_to_binary(out), false]
      {:need_dictionary, _, _} -> RuBEAM.RubyError.raise!("Zlib::NeedDict", "need dictionary")
    end
  rescue
    e in ErlangError -> RuBEAM.RubyError.raise!("Zlib::DataError", if(e.original == :data_error, do: "incorrect header check", else: inspect(e.original)))
  end

  # Whether the data ended where it says it does
  def inflated(z) do
    :zlib.inflateEnd(z)
    true
  rescue
    ErlangError -> false
  end

  def deflate_part(z, data, flush),
    do: z |> :zlib.deflate(bytes(data), case(flush, do: (0 -> :none; 3 -> :full; 4 -> :finish; _ -> :sync))) |> IO.iodata_to_binary()

  def close_stream(z), do: (:zlib.close(z); nil)

  def crc32(data, crc), do: :erlang.crc32(crc, bytes(data))
  def adler32(data, adler), do: :erlang.adler32(adler, bytes(data))

  # (a SafeBuffer's to_s is itself: a page Rack::Deflater compresses)
  defp bytes(%RuBEAM.Obj{ivars: %{__value__: s}}) when is_binary(s), do: s
  defp bytes(s), do: s

  defp level(nil), do: :default
  defp level(-1), do: :default
  defp level(n) when is_integer(n) and n in 0..9, do: n
  defp level(_), do: :default
end
