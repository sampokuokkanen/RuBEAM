defmodule RuBEAM.Native.Carried do
  @moduledoc """
  A dependency's NIF, carried in RuBEAM. One can't load from inside the escript
  archive: there, the shared library and its loader module are written out to
  the cache directory once and loaded from disk.
  """

  alias RuBEAM.RubyError

  @doc "Loads `mod` of the dependency `app` if it isn't: `so` is its library's file name, `so_bin` and `beam_bin` the two files"
  def load!(app, mod, so, so_bin, beam_bin) do
    key = {__MODULE__, mod}

    # (one process at a time: loading a module again while another runs it stops that one)
    if not :persistent_term.get(key, false) do
      :global.trans({key, self()}, fn -> if not :persistent_term.get(key, false), do: load(app, mod, so, so_bin, beam_bin) end, [node()])
      :persistent_term.put(key, true)
    end

    :ok
  end

  # the library is on disk (mix run, a release): the normal loader; inside the
  # escript archive it isn't
  defp load(app, mod, so, so_bin, beam_bin) do
    if not (File.dir?(to_string(:code.priv_dir(app))) and Code.ensure_loaded?(mod)), do: load_extracted(app, mod, so, so_bin, beam_bin)
  end

  # cache dir/nif/<hash>/<app>/{ebin,priv}: on the code path ahead of the
  # escript's copy, so the loader's :code.priv_dir(app) finds the library
  defp load_extracted(app, mod, so, so_bin, beam_bin) do
    hash = :crypto.hash(:md5, so_bin) |> Base.encode16(case: :lower)
    root = Path.join([RuBEAM.Cache.dir(), "nif", hash, "#{app}"])
    ebin = Path.join(root, "ebin")
    so = Path.join([root, "priv", so])

    if not File.regular?(so) do
      File.mkdir_p!(ebin)
      File.mkdir_p!(Path.dirname(so))
      File.write!(Path.join(ebin, "#{mod}.beam"), beam_bin)
      tmp = so <> ".#{System.unique_integer([:positive])}"
      File.write!(tmp, so_bin)
      File.rename!(tmp, so)
    end

    Code.prepend_path(ebin)
    :code.purge(mod)

    case :code.load_abs(String.to_charlist(Path.join(ebin, "#{mod}"))) do
      {:module, ^mod} -> :ok
      err -> RubyError.raise!("LoadError", "cannot load #{app}'s NIF (#{inspect(err)})")
    end
  end
end
