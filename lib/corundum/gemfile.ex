defmodule Corundum.Gemfile do
  @moduledoc """
  The gems an application's Gemfile.lock names, for `require` (Corundum.Loader),
  as under Bundler: those versions, and no others. The lock is the one of
  `BUNDLE_GEMFILE`, or the first found from the current directory upwards.
  Without one, a require takes the newest installed gem, as RubyGems does.

  Gems aren't installed here: CRuby's `bundle install` puts them where they're
  looked for (the gem directories, `BUNDLE_PATH`, and for `git:` gems
  `bundler/gems`). `path:` gems are read where they are.
  """

  @doc "the lock's path, or nil"
  def lock_path do
    cached(:path, fn ->
      case System.get_env("BUNDLE_GEMFILE") do
        g when g not in [nil, ""] -> g |> Path.expand() |> lock_of() |> existing()
        _ -> up(File.cwd!())
      end
    end)
  end

  defp lock_of(gemfile), do: if(Path.basename(gemfile) == "gems.rb", do: Path.join(Path.dirname(gemfile), "gems.locked"), else: gemfile <> ".lock")
  defp existing(p), do: if(File.regular?(p), do: p)

  defp up(dir) do
    found = Enum.find_value(["Gemfile.lock", "gems.locked"], &existing(Path.join(dir, &1)))

    cond do
      found -> found
      Path.dirname(dir) == dir -> nil
      true -> up(Path.dirname(dir))
    end
  end

  @doc "what the cache key of a program needs of it"
  def digest, do: if(p = lock_path(), do: {p, :erlang.md5(File.read!(p))})

  @doc "[{gem's name, its lib/ or nil when it isn't installed}], or nil without a lock"
  def libs(gem_dirs) do
    if p = lock_path() do
      cached(:libs, fn ->
        dirs = bundle_dirs(Path.dirname(p)) ++ gem_dirs
        for {name, version, source} <- parse(File.read!(p)), do: {name, version, lib(name, version, source, dirs, Path.dirname(p))}
      end)
    end
  end

  @doc "why a file wasn't found, given the installed copy a program without a lock would take"
  def why(file, installed, gem_dirs) do
    with [_ | _] = libs <- libs(gem_dirs) do
      gem = installed && gem_name(installed)
      missing = for {name, version, nil} <- libs, name == gem or (gem == nil and name == file |> Path.rootname() |> String.split("/") |> hd()), do: "#{name} #{version}"

      cond do
        missing != [] -> ". #{lock_path()} has #{hd(missing)}, which isn't installed: run `bundle install` with CRuby"
        gem != nil and not List.keymember?(libs, gem, 0) -> ". It's in the gem #{gem}, which #{lock_path()} doesn't have: add it to the Gemfile"
        true -> ""
      end
    else
      _ -> ""
    end
  end

  defp gem_name(path) do
    case Regex.run(~r{^.*/gems/([^/]+?)-\d[^/]*/}, path) do
      [_, name] -> name
      nil -> nil
    end
  end

  @doc "[{name, version, :gem | {:git, remote, revision} | {:path, remote}}]"
  def parse(text) do
    {_, found} =
      text
      |> String.split(~r/\r?\n/)
      |> Enum.reduce({nil, []}, fn line, {source, found} ->
        cond do
          line in ["GEM", "PLUGIN SOURCE"] -> {%{kind: :gem}, found}
          line == "GIT" -> {%{kind: :git}, found}
          line == "PATH" -> {%{kind: :path}, found}
          Regex.match?(~r/^\S/, line) -> {nil, found}
          source == nil -> {nil, found}
          m = Regex.run(~r/^  (remote|revision): (.*)$/, line) -> {Map.put(source, Enum.at(m, 1), Enum.at(m, 2)), found}
          # (a gem's own dependencies are two spaces further in)
          m = Regex.run(~r/^    ([^\s(]+) \(([^)]+)\)$/, line) -> {source, [{Enum.at(m, 1), Enum.at(m, 2), source(source)} | found]}
          true -> {source, found}
        end
      end)

    # (a gem locked for several platforms: the plain version or this machine's is what's installed)
    found |> Enum.reverse() |> Enum.map(fn {n, v, s} -> {n, v |> String.split("-") |> hd(), s} end) |> Enum.uniq()
  end

  defp source(%{kind: :gem}), do: :gem
  defp source(%{kind: :git} = s), do: {:git, s["remote"], s["revision"]}
  defp source(%{kind: :path} = s), do: {:path, s["remote"]}

  defp lib(name, version, :gem, dirs, _root) do
    Enum.find_value(dirs, fn dir ->
      base = Path.join([dir, "gems", "#{name}-#{version}"])
      Enum.find_value([base | Path.wildcard(base <> "-*")], &directory(Path.join(&1, "lib")))
    end)
  end

  defp lib(name, _, {:git, remote, revision}, dirs, _root) do
    repo = remote |> String.trim_trailing("/") |> Path.basename(".git")
    Enum.find_value(dirs, &gemspec_lib(Path.join([&1, "bundler", "gems", "#{repo}-#{String.slice(revision || "", 0, 12)}"]), name))
  end

  defp lib(name, _, {:path, remote}, _dirs, root), do: gemspec_lib(Path.expand(remote, root), name)

  # (a repository of several gems, as Rails', has each in its own directory)
  defp gemspec_lib(dir, name) do
    [Path.join(dir, "#{name}.gemspec") | Path.wildcard(Path.join([dir, "*", "#{name}.gemspec"]))]
    |> Enum.find_value(&(File.regular?(&1) && directory(Path.join(Path.dirname(&1), "lib"))))
  end

  defp directory(d), do: if(File.dir?(d), do: d)

  # `bundle config set path vendor/bundle`
  defp bundle_dirs(root) do
    path =
      System.get_env("BUNDLE_PATH") ||
        with {:ok, c} <- File.read(Path.join([root, ".bundle", "config"])),
             [_, p] <- Regex.run(~r/^BUNDLE_PATH: "?([^"\n]+)"?$/m, c) do
          p
        else
          _ -> nil
        end

    if path in [nil, ""], do: [], else: path |> Path.expand(root) |> Path.join("ruby/*") |> Path.wildcard()
  end

  defp cached(key, fun) do
    case Process.get({__MODULE__, key}, :none) do
      :none -> tap(fun.(), &Process.put({__MODULE__, key}, &1))
      v -> v
    end
  end
end
