defmodule RuBEAM.Native.Startup do
  @moduledoc """
  The files Rails loads by their paths as it boots (config/initializers,
  config/environments, config/routes.rb, locale files written in Ruby): a block each, defined before
  `initialize!` (RuBEAM.Loader.startup_files) and called by Rails' `load` or
  `require` of the path.
  """

  def define(path, block) do
    :persistent_term.put({__MODULE__, real(path)}, block)
    nil
  end

  @doc "{path, block} of a file compiled in, or nil"
  def file(path) do
    path = with_ext(path)

    with nil <- :persistent_term.get({__MODULE__, path}, nil), nil <- :persistent_term.get({__MODULE__, real(path)}, nil) do
      nil
    else
      block -> {path, block}
    end
  end

  @doc "the block of a file compiled in, or nil (translations written in Ruby: what it ends with is asked for)"
  def block(path), do: with({_, block} <- file(path), do: block)

  @doc "`load` runs it each time, `require` once: false then, as in Ruby"
  def run(how, {path, block}, env) do
    key = {__MODULE__, :ran, path}

    if how == "require" and :persistent_term.get(key, false) do
      false
    else
      :persistent_term.put(key, true)
      RuBEAM.Interpreter.call(block, "call", [], nil, nil, env)
      true
    end
  end

  defp with_ext(path), do: if(Path.extname(path) == ".rb", do: path, else: path <> ".rb")

  # (Rails' root is a real path: /tmp is /private/tmp on a Mac)
  defp real(path) do
    path
    |> Path.expand()
    |> Path.split()
    |> Enum.reduce("", fn part, dir ->
      p = Path.join(dir, part)

      case :file.read_link(p) do
        {:ok, to} -> to |> to_string() |> Path.expand(dir)
        _ -> p
      end
    end)
  end
end
