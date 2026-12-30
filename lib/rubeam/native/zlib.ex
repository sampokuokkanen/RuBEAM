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
  rescue
    _ -> stream_error!()
  end

  def open_inflate(bits) do
    z = :zlib.open()
    :ok = :zlib.inflateInit(z, bits)
    z
  rescue
    _ -> stream_error!()
  end

  defp stream_error!, do: RuBEAM.RubyError.raise!("Zlib::StreamError", "stream error")

  # [what came out, whether there's more without more data]
  # (first: whether it's the stream's first data. zlib says no more than that it's wrong)
  def inflate_part(z, data, first) do
    case :zlib.safeInflate(z, bytes(data)) do
      {:continue, out} -> [IO.iodata_to_binary(out), true]
      {:finished, out} -> [IO.iodata_to_binary(out), false]
      {:need_dictionary, _, _} -> RuBEAM.RubyError.raise!("Zlib::NeedDict", "need dictionary")
    end
  rescue
    ErlangError -> RuBEAM.RubyError.raise!("Zlib::DataError", if(first and not header?(data), do: "incorrect header check", else: "invalid compressed data"))
  end

  defp header?(<<0x1F, 0x8B, _::binary>>), do: true
  defp header?(<<a, b, _::binary>>), do: rem(a * 256 + b, 31) == 0 and rem(a, 16) == 8
  defp header?(_), do: false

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
