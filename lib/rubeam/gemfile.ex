defmodule RuBEAM.Gemfile do
  @moduledoc """
  The gems an application's Gemfile.lock names, for `require` (RuBEAM.Loader),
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
  def digest do
    if p = lock_path() do
      gemfile = with({:ok, src} <- File.read(gemfile_path()), do: src)
      {p, :erlang.md5(File.read!(p)), :erlang.phash2(gemfile), groups()}
    end
  end

  @doc "the Gemfile the lock is of"
  def gemfile_path do
    p = lock_path()
    if Path.basename(p) == "gems.locked", do: Path.join(Path.dirname(p), "gems.rb"), else: Path.rootname(p)
  end

  @doc "`Rails.env`"
  def env, do: Enum.find_value(["RAILS_ENV", "RACK_ENV"], "development", &(System.get_env(&1) not in [nil, ""] && System.get_env(&1)))

  @doc "`Rails.groups`, as Bundler.require gets them"
  def groups do
    ["default", env() | String.split(System.get_env("RAILS_GROUPS") || "", ",", trim: true)]
  end

  @doc """
  What `Bundler.require(*groups)` requires: [{gem, [file] | :default}] in the
  Gemfile's order. The Gemfile is read, not run: `gem` and `group … do` with
  literal arguments. Anything that could add a gem otherwise raises.
  """
  def requires(groups) do
    path = gemfile_path()
    %{"statements" => %{"body" => stmts}} = path |> File.read!() |> RuBEAM.Parser.parse!(path)
    for {gem, files, of} <- gems(stmts, ["default"], path), files != [], Enum.any?(of, &(&1 in groups)), do: {gem, files}
  end

  defp gems(stmts, groups, path), do: Enum.flat_map(stmts, &gem_line(&1, groups, path))

  defp gem_line(%{"type" => "call_node", "receiver" => nil, "name" => "gem", "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => name} | rest]}}, groups, path) do
    opts =
      for %{"elements" => els} <- rest, %{"key" => %{"unescaped" => k}, "value" => v} <- els, k in ["require", "group", "groups"], into: %{} do
        {k, literal(v) || raise(RuBEAM.Loader.Error, message: "#{path}:#{v["line"]}: `#{k}:` of the gem #{name} isn't a literal, and the Gemfile is read, not run")}
      end

    files =
      case opts["require"] do
        nil -> :default
        [true] -> :default
        [false] -> []
        files -> files
      end

    [{name, files, opts["group"] || opts["groups"] || groups}]
  end

  defp gem_line(%{"type" => "call_node", "receiver" => nil, "name" => n, "block" => %{"body" => body}} = c, groups, path) when n in ~w(group source git path platform platforms github) do
    of = if n == "group", do: for(a <- c["arguments"]["arguments"], g <- literal(a) || [], do: g), else: groups
    gems((body || %{})["body"] || [], of, path)
  end

  # (what an `override` did is in the lock: `slim-i18n` is there in place of `i18n`)
  defp gem_line(%{"type" => "call_node", "receiver" => nil, "name" => n}, _, _) when n in ~w(source git_source ruby override), do: []

  defp gem_line(st, _, path) do
    raise RuBEAM.Loader.Error,
      message: "#{path}:#{st["line"]}: the Gemfile is read, not run: only `gem`, `group`, `source`, `git_source`, `ruby` and `override` " <>
                 "with literal arguments are understood. Require the gems by name in place of Bundler.require"
  end

  defp literal(%{"type" => t, "unescaped" => s}) when t in ["string_node", "symbol_node"], do: [s]
  defp literal(%{"type" => "false_node"}), do: [false]
  defp literal(%{"type" => "true_node"}), do: [true]
  defp literal(%{"type" => "array_node", "elements" => els}) do
    ls = Enum.map(els, &literal/1)
    if Enum.all?(ls), do: Enum.concat(ls)
  end
  defp literal(_), do: nil

  @doc "[{gem's name, its lib/ or nil when it isn't installed}], or nil without a lock"
  def libs(gem_dirs) do
    if p = lock_path() do
      cached(:libs, fn ->
        # (a bundle with a path of its own has all its gems there)
        dirs = with([] <- bundle_dirs(Path.dirname(p)), do: gem_dirs)
        text = File.read!(p)
        for {name, version, source} <- load_order(parse(text), dependencies(text)), do: {name, version, lib(name, version, source, dirs, Path.dirname(p))}
      end)
    end
  end

  @doc "The directories the lock's gems are looked for in, while one of them isn't installed; [] when all are"
  def incomplete(gem_dirs) do
    if Enum.any?(libs(gem_dirs) || [], &match?({_, _, nil}, &1)), do: with([] <- bundle_dirs(Path.dirname(lock_path())), do: gem_dirs), else: []
  end

  @doc "Where a gem of the lock is installed, or nil (Gem::Specification#full_gem_path)"
  def directory_of(name) do
    Enum.find_value(libs(RuBEAM.Loader.gem_dirs()) || [], fn {n, _, lib} -> if n == name and lib != nil, do: Path.dirname(lib) end) || without_lib(name)
  end

  # (a gem of assets or of an engine's app/ alone)
  defp without_lib(name) do
    if p = lock_path() do
      root = Path.dirname(p)
      dirs = with([] <- bundle_dirs(root), do: RuBEAM.Loader.gem_dirs())
      Enum.find_value(p |> File.read!() |> parse(), fn {n, version, source} -> if n == name, do: lib(name, version, source, dirs, root, "") end)
    end
  end

  @doc "[[name, version]] of the lock's gems, for Gem::Specification; none without a lock"
  def locked do
    if p = lock_path() do
      # (nokogiri 1.18.0-arm64-darwin: the platform isn't the version)
      cached(:locked, fn -> for {name, version, _} <- p |> File.read!() |> parse(), uniq: true, do: [name, version |> String.split("-") |> hd()] end)
    else
      []
    end
  end

  @doc "The locked version of the gem whose module is `Faraday`, or nil"
  def version(module) do
    plain = &(&1 |> String.downcase() |> String.replace(["-", "_"], ""))
    Enum.find_value(locked(), fn [name, v] -> plain.(name) == plain.(module) && v end)
  end

  @doc "Two versions, as Gem::Version orders them (`2.0.rc1` comes before `2.0`): :lt, :eq or :gt"
  def compare(a, b), do: compare_segments(segments(a), segments(b))

  defp segments(v), do: for([s] <- Regex.scan(~r/\d+|[a-z]+/i, v), do: if(s =~ ~r/\A\d/, do: String.to_integer(s), else: s))

  defp compare_segments([], []), do: :eq
  defp compare_segments([], b), do: compare_segments([0], b)
  defp compare_segments(a, []), do: compare_segments(a, [0])
  defp compare_segments([x | a], [x | b]), do: compare_segments(a, b)
  defp compare_segments([x | _], [y | _]) when is_integer(x) == is_integer(y), do: if(x < y, do: :lt, else: :gt)
  defp compare_segments([x | _], _), do: if(is_integer(x), do: :gt, else: :lt)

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

  # Bundler's order of the load path: a gem before those it depends on, so that
  # a file two gems have is the dependent's (resque has its own copy of Active
  # Job's resque_adapter.rb)
  defp load_order(gems, deps) do
    by_name = Map.new(gems, &{elem(&1, 0), &1})
    {order, _} = by_name |> Map.keys() |> Enum.sort() |> Enum.reduce({[], MapSet.new()}, &visit(&1, &2, deps, by_name))

    # (actioncable-next is Rails master's Action Cable for the Rails before it. Rails' own is the one the shims fit)
    {backport, order} = Enum.split_with(order, &(elem(&1, 0) == "actioncable-next"))
    order ++ backport
  end

  defp visit(name, {order, seen}, deps, by_name) do
    if MapSet.member?(seen, name) or not is_map_key(by_name, name) do
      {order, seen}
    else
      {order, seen} = Enum.reduce(deps[name] || [], {order, MapSet.put(seen, name)}, &visit(&1, &2, deps, by_name))
      {[by_name[name] | order], seen}
    end
  end

  @doc "%{gem => the gems it depends on}, from the lock"
  def dependencies(text) do
    text
    |> String.split(~r/\r?\n/)
    |> Enum.reduce({nil, %{}}, fn line, {gem, deps} ->
      cond do
        m = Regex.run(~r/^    ([^\s(]+) \(/, line) -> {Enum.at(m, 1), deps}
        m = Regex.run(~r/^      ([^\s(!]+)/, line) -> {gem, Map.update(deps, gem, [Enum.at(m, 1)], &(&1 ++ [Enum.at(m, 1)]))}
        true -> {gem, deps}
      end
    end)
    |> elem(1)
  end

  defp source(%{kind: :gem}), do: :gem
  defp source(%{kind: :git} = s), do: {:git, s["remote"], s["revision"]}
  defp source(%{kind: :path} = s), do: {:path, s["remote"]}

  defp lib(name, version, source, dirs, root, sub \\ "lib")

  defp lib(name, version, :gem, dirs, _root, sub) do
    Enum.find_value(dirs, fn dir ->
      base = Path.join([dir, "gems", "#{name}-#{version}"])
      Enum.find_value([base | Path.wildcard(base <> "-*")], &directory(Path.join(&1, sub)))
    end)
  end

  defp lib(name, _, {:git, remote, revision}, dirs, _root, sub) do
    repo = remote |> String.trim_trailing("/") |> Path.basename(".git")
    Enum.find_value(dirs, &gemspec_lib(Path.join([&1, "bundler", "gems", "#{repo}-#{String.slice(revision || "", 0, 12)}"]), name, sub))
  end

  defp lib(name, _, {:path, remote}, _dirs, root, sub), do: gemspec_lib(Path.expand(remote, root), name, sub)

  # (a repository of several gems, as Rails', has each in its own directory)
  defp gemspec_lib(dir, name, sub) do
    [Path.join(dir, "#{name}.gemspec") | Path.wildcard(Path.join([dir, "*", "#{name}.gemspec"]))]
    |> Enum.find_value(&(File.regular?(&1) && directory(Path.join(Path.dirname(&1), sub))))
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
