defmodule RuBEAM.Loader do
  @moduledoc """
  `require` / `require_relative` work like Elixir's compile-time module loading:
  the required file is parsed once and its top-level statements are spliced in
  where the `require` was, before compilation. Nothing is loaded at runtime, so a
  missing file is a compile-time error, not a `LoadError` halfway through a run.

    * `require_relative "x"`: relative to the requiring file
    * `require "a/b"`: searched in the requiring file's directory, its `lib/`,
      and every `-I` directory (like `$LOAD_PATH`)
    * requiring the same file twice is a no-op, as in Ruby
    * stdlib libraries whose features are built into RuBEAM are no-ops
    * gems with a native shim (`shims/*.rb`, see RuBEAM.Native) load the shim
      instead of the gem: the gem's C extension can't run on the BEAM
  """
  alias RuBEAM.Parser

  defmodule Error do
    defexception [:message]
  end

  # core classes that are shims: loaded when a program uses them without a require
  # (a patch's appended code is a file of its own, named for the gem file)
  @patch_suffix " (rubeam patch)"
  @autoload %{"Gem" => "rubygems", "Pathname" => "pathname", "Set" => "set", "Time" => "time", "Mutex" => "thread", "Thread" => "thread", "Queue" => "thread",
              "ConditionVariable" => "thread", "Monitor" => "monitor", "MonitorMixin" => "monitor",
              "RbConfig" => "rbconfig", "Fiber" => "fiber", "Rational" => "rational", "copy_stream" => "io/copy_stream", "lazy" => "lazy", "to_set" => "set",
              "ObjectSpace" => "rubeam/object_space", "Random" => "rubeam/random", "Warning" => "rubeam/warning", "Marshal" => "rubeam/marshal", "ARGF" => "rubeam/argf",
              "caller_locations" => "rubeam/backtrace", "caller" => "rubeam/backtrace",
              "File.stat" => "file_stat"}

  def expand(ast, file, load_path \\ []) do
    Process.put(:rubeam_files, :persistent_term.get(:rubeam_files, %{}))

    try do
      do_expand(ast, file, load_path)
    after
      :persistent_term.put(:rubeam_files, Process.delete(:rubeam_files))
    end
  end

  defp do_expand(ast, file, load_path) do
    Process.put(:rubeam_load_path, load_path)
    Process.delete(:rubeam_app_root)
    # (a process may compile several programs, and each reads shims of its own: shim_body/2)
    for k <- [:rubeam_shim_classes, :rubeam_shim_methods], do: Process.delete(k)
    note_settings(ast["statements"], [])
    Process.delete(:rubeam_hook_constants)
    ast = ast |> set_superclasses() |> hook_constants(nil) |> RuBEAM.Devise.written_out() |> RuBEAM.FriendlyId.written_out() |> application_helpers()
    Process.put(:rubeam_main_classes, ast |> body() |> class_names())
    {stmts, seen} = expand_stmts(ast |> body() |> mark_entry() |> Enum.map(&chosen_require/1), file, load_path, MapSet.new([Path.expand(file)]))
    {stmts, seen} = application_files(stmts, file, load_path, seen)
    {stmts, seen} = autoloads(stmts, file, load_path, seen)
    stmts = stmts |> Enum.reject(&is_map_key(&1, "__file")) |> raise_unloadable()

    stmts = core_autoloads(stmts, stmts, file, load_path, seen)
    # (once every file is there: the hook's may be autoloaded after those that use it)
    stmts = if Process.get(:rubeam_hook_constants), do: Enum.flat_map(stmts, &with_hook_constant/1), else: stmts
    # (for loaded?: a shim has no path)
    Process.put(:rubeam_files, for("shim:" <> _ = k <- seen, into: files(), do: {k, true}))
    stmts = if MapSet.member?(seen, "rubeam/views"), do: stmts ++ [Process.delete(:rubeam_views_base) | RuBEAM.Views.helpers(stmts)], else: stmts
    stmts = stmts |> global_aliases() |> RuBEAM.KeptQueries.run()
    ast
    |> put_in(["statements"], %{"type" => "statements_node", "body" => stmts, "line" => ast["line"] || 1})
    |> update_in(["statements"], &(&1 |> RuBEAM.Noticed.run() |> RuBEAM.AssociationMethods.run() |> RuBEAM.Compiler.Structs.attr_lists()))
    |> then(&(&1 |> RuBEAM.Desugar.program() |> RuBEAM.Lower.run() |> RuBEAM.Sent.run(RuBEAM.Sent.own?(&1))))
  end

  # `alias $CHILD_STATUS $?` (all there is in Ruby's English.rb): the one name
  # for the other, in the whole program
  defp global_aliases(stmts) do
    {aliases, rest} = Enum.split_with(stmts, &match?(%{"type" => "alias_node", "new_name" => "$" <> _}, &1))
    names = Map.new(aliases, &{&1["new_name"], &1["old_name"]})
    if names == %{}, do: stmts, else: rename_globals(rest, names)
  end

  defp rename_globals(%{"type" => "global_variable_" <> _ = t, "name" => g} = n, names) do
    n = Map.new(n, fn {k, v} -> {k, rename_globals(v, names)} end)

    case names[g] do
      nil -> n
      # (`$MATCH`: `$&` is read from the last match, not a variable)
      "$" <> c = old when t == "global_variable_read_node" and c in ["&", "`", "'", "+"] -> %{n | "type" => "back_reference_read_node", "name" => old}
      old -> %{n | "name" => old}
    end
  end

  defp rename_globals(%{} = n, names) when not is_struct(n), do: Map.new(n, fn {k, v} -> {k, rename_globals(v, names)} end)
  defp rename_globals(l, names) when is_list(l), do: Enum.map(l, &rename_globals(&1, names))
  defp rename_globals(x, _), do: x

  defp expand_stmts(stmts, file, load_path, seen) do
    prev = Process.put(:rubeam_loader_at, {file, load_path})

    try do
      do_expand_stmts(stmts, file, load_path, seen)
    after
      Process.put(:rubeam_loader_at, prev)
    end
  end

  defp do_expand_stmts(stmts, file, load_path, seen) do
    Enum.flat_map_reduce(stmts, seen, fn st, seen ->
      st = if module_of_begins?(st), do: update_in(st["body"]["body"], &Enum.flat_map(&1, fn s -> definitions_if_loaded(s, file, load_path) || [s] end)), else: st
      note_constants(st)

      case glob_requires(st, file) || definitions_if_loaded(st, file, load_path) do
        nil -> expand_one(st, file, load_path, seen)
        stmts -> expand_stmts(stmts, file, load_path, seen)
      end
    end)
  end

  # (in a module as well: `module Sidekiq; begin; require "rails"; class Rails < ::Rails::Engine … end`)
  defp module_of_begins?(%{"type" => "module_node", "body" => %{"body" => b}}) when is_list(b), do: Enum.any?(b, &(&1["type"] == "begin_node"))
  defp module_of_begins?(_), do: false

  # `begin; gem "activejob"; require "active_job"; class X … end; rescue LoadError; end` at the
  # top of a file: whether what it needs is here is known now, and the classes are the
  # program's, as they're outside a `begin`. What ran before a `require` that fails did run.
  # (Where it can't be told what's rescued, it stays a `begin`, whose classes don't compile)
  defp definitions_if_loaded(%{"type" => "begin_node", "statements" => %{"body" => stmts}, "rescue_clause" => %{"subsequent" => nil, "exceptions" => [_ | _] = errors} = r} = b,
         file, load_path) do
    if b["else_clause"] == nil and b["ensure_clause"] == nil and Enum.any?(stmts, &(&1["type"] in ["class_node", "module_node"])) and
         Enum.all?(errors, &(RuBEAM.Compiler.Namespaces.path_name(&1) in ["LoadError", "Gem::LoadError", "Gem::MissingSpecError"])) do
      {ran, rest} = Enum.split_while(stmts, &(statement_error(&1, file, load_path) == nil))
      names = Enum.map(errors, &RuBEAM.Compiler.Namespaces.path_name/1)

      cond do
        Enum.any?(ran, &raises?/1) -> nil
        rest == [] -> stmts
        required(hd(rest)) == nil or r["reference"] != nil -> nil
        # (`gem "x"` is what raises a Gem::LoadError; a `require` alone doesn't)
        "LoadError" in names or Enum.any?(ran, &(&1["type"] == "call_node" and &1["name"] == "gem")) -> ran ++ ((r["statements"] || %{})["body"] || [])
        true -> nil
      end
    end
  end

  defp definitions_if_loaded(_, _, _), do: nil

  # (as it runs: not in a method's body)
  defp raises?(%{"type" => "def_node"}), do: false
  defp raises?(%{"type" => "call_node", "name" => n, "receiver" => nil}) when n in ["raise", "fail"], do: true
  defp raises?(%{} = n), do: Enum.any?(n, fn {_, v} -> raises?(v) end)
  defp raises?(l) when is_list(l), do: Enum.any?(l, &raises?/1)
  defp raises?(_), do: false

  # `Dir.glob(File.expand_path("core_ext/*.rb", __dir__)).sort.each { |path| require path }`
  # (also `Dir[...]`): one `require "<file>"` per match, in sorted order
  # `Dir.glob("#{__dir__}/smtp/auth_*.rb") do |r| require_relative r end`: as with `each`
  defp glob_requires(%{"type" => "call_node", "name" => "glob", "receiver" => %{"type" => "constant_read_node", "name" => "Dir"},
                       "block" => %{"type" => "block_node"}} = c, file),
    do: glob_requires(%{c | "name" => "each", "receiver" => %{c | "block" => nil}, "arguments" => nil}, file)

  defp glob_requires(%{"type" => "call_node", "name" => "each", "receiver" => recv,
                       "block" => %{"type" => "block_node", "parameters" => bp, "body" => %{"body" => [body]}}} = c, file) do
    recv =
      case recv do
        %{"type" => "call_node", "name" => "sort", "arguments" => nil, "block" => nil, "receiver" => r} -> r
        r -> r
      end

    with %{"type" => "call_node", "name" => g, "receiver" => %{"type" => "constant_read_node", "name" => "Dir"},
           "arguments" => %{"arguments" => [pat]}} when g in ["glob", "[]"] <- recv,
         {:ok, pattern} <- glob_pattern(pat, file),
         %{"parameters" => %{"requireds" => [%{"name" => var}]}} <- bp,
         %{"type" => "call_node", "receiver" => nil, "name" => req, "block" => nil,
           "arguments" => %{"arguments" => [%{"type" => "local_variable_read_node", "name" => ^var}]}} when req in ["require", "require_relative"] <- body do
      l = c["line"]

      for path <- pattern |> RuBEAM.Cache.glob() |> Enum.sort() do
        %{"type" => "call_node", "receiver" => nil, "name" => "require", "block" => nil, "line" => l,
          "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "string_node", "unescaped" => path, "line" => l}]}}
      end
    else
      _ -> literal_requires(c)
    end
  end

  defp glob_requires(%{"type" => "call_node", "name" => "each", "receiver" => %{"type" => "array_node"}} = c, _file), do: literal_requires(c)

  # `Bundler.require(*Rails.groups)`: the requires of the Gemfile's gems
  defp glob_requires(%{"type" => "call_node", "name" => "require", "receiver" => %{"type" => "constant_read_node", "name" => "Bundler"}} = c, file) do
    if RuBEAM.Gemfile.lock_path() == nil, do: raise(Error, message: "#{file}:#{c["line"]}: Bundler.require: no Gemfile.lock here (BUNDLE_GEMFILE, or the current directory up)")
    l = c["line"]

    groups =
      Enum.flat_map((c["arguments"] || %{})["arguments"] || [], fn
        %{"type" => t, "unescaped" => g} when t in ["symbol_node", "string_node"] -> [g]
        # (`*Rails.groups`)
        %{"type" => "splat_node"} -> RuBEAM.Gemfile.groups()
        _ -> raise Error, message: "#{file}:#{l}: Bundler.require takes names of groups, or *Rails.groups"
      end)

    for {gem, files} <- RuBEAM.Gemfile.requires(if(groups == [], do: ["default"], else: groups)), f <- gem_requires(gem, files, file) do
      %{"type" => "call_node", "receiver" => nil, "name" => "require", "block" => nil, "line" => l,
        "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "string_node", "unescaped" => f, "line" => l}]}}
    end
  end

  defp glob_requires(_, _), do: nil

  # `%w[active_record/railtie …].each { |r| begin; require r; rescue LoadError; end }`
  # (rails/all): a require for each, in order, loaded when found if it's rescued
  defp literal_requires(%{"type" => "call_node", "name" => "each",
                       "receiver" => %{"type" => "array_node", "elements" => [_ | _] = names},
                       "block" => %{"type" => "block_node", "parameters" => %{"parameters" => %{"requireds" => [%{"name" => var}]}}, "body" => body}} = c) do
    {body, optional?} =
      case body do
        # (a do block's own rescue, or a begin … end in it)
        %{"type" => "begin_node", "rescue_clause" => %{}} = b -> {b["statements"], true}
        %{"body" => [%{"type" => "begin_node", "rescue_clause" => %{}} = b]} -> {b["statements"], true}
        b -> {b, false}
      end

    with %{"body" => [%{"type" => "call_node", "receiver" => nil, "name" => req, "block" => nil,
                        "arguments" => %{"arguments" => [%{} = path]}} = call]} when req in ["require", "require_relative"] <- body,
         true <- Enum.all?(names, &(&1["type"] == "string_node")),
         # (also `require File.expand_path("../sawyer/#{f}", __FILE__)`)
         paths = Enum.map(names, &static_string(path, %{var => &1["unescaped"]}, nil)),
         true <- Enum.all?(paths) do
      for path <- paths do
        call = %{call | "arguments" => %{call["arguments"] | "arguments" => [%{"type" => "string_node", "unescaped" => path, "line" => c["line"]}]}}
        if optional?, do: Map.put(call, "__optional", true), else: call
      end
    else
      _ -> nil
    end
  end

  defp literal_requires(_), do: nil

  # a gem's own file, or the one with a / for each -; a gem with neither has
  # nothing to require, as Bundler has it
  # (nor has a web server: RuBEAM's is Bandit)
  # (servers; debug, which works through CRuby's own hooks; and tools for development that
  # parse Ruby or HTML with a parser in C: flay, and reactionview, whose Herb checks templates)
  defp gem_requires(gem, _, _) when gem in ~w(puma falcon unicorn thruster debug flay reactionview), do: []
  defp gem_requires(gem, :default, file), do: [gem, String.replace(gem, "-", "/")] |> Enum.filter(&resolve("require", &1, file, [])) |> Enum.take(1)
  defp gem_requires(_, files, _), do: files

  # (the parser has already made `__dir__` a string)
  defp glob_pattern(%{"type" => "string_node", "unescaped" => p}, file), do: {:ok, Path.expand(p, Path.dirname(file))}

  defp glob_pattern(%{"type" => "call_node", "name" => "expand_path", "receiver" => %{"type" => "constant_read_node", "name" => "File"},
                      "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => p}, dir]}}, file) do
    case dir do
      %{"type" => "string_node", "unescaped" => d} -> {:ok, Path.expand(p, d)}
      %{"type" => "call_node", "name" => "__dir__", "receiver" => nil} -> {:ok, Path.expand(p, Path.dirname(file))}
      _ -> :error
    end
  end

  defp glob_pattern(%{"type" => "interpolated_string_node"} = n, file) do
    if p = static_string(n, %{"__dir__" => Path.dirname(file)}, nil), do: {:ok, Path.expand(p, Path.dirname(file))}, else: :error
  end

  defp glob_pattern(_, _), do: :error

  # `require_relative "stores/#{BACKENDS.fetch(RUBY_ENGINE, "mutex")}"`: which file isn't
  # known when compiling, but when the directory has one, it's that or a LoadError
  defp only_file(%{"type" => "call_node", "receiver" => nil, "name" => "require_relative", "block" => nil,
                   "arguments" => %{"arguments" => [%{"type" => "interpolated_string_node", "line" => l, "parts" => [%{"type" => "string_node", "unescaped" => prefix}, _]}]} = args} = st, file) do
    with true <- String.ends_with?(prefix, "/"),
         [one] <- Path.wildcard(Path.join(Path.expand(prefix, Path.dirname(file)), "*.rb")) do
      %{st | "arguments" => %{args | "arguments" => [%{"type" => "string_node", "unescaped" => prefix <> Path.basename(one, ".rb"), "line" => l}]}}
    else
      _ -> st
    end
  end

  defp only_file(st, _), do: st

  # A file required within a method, that uses what this statement defines as it
  # loads, goes after it: ActiveJob::Serializers.make_shareable! requires
  # active_job/arguments, whose load hook adds to the serializers
  defp needs_first?(req, st, file, load_path) do
    with {kind, name} <- required(req),
         true <- name in method_requires(st, false),
         path when is_binary(path) <- resolve(kind, name, file, load_path) do
      uses = file_uses(path)

      Enum.any?(defined_names(st, []), fn full ->
        {c, prefix} = full |> String.split("::") |> List.pop_at(-1)
        # (a definition's own name is there with no module around it)
        Enum.any?(Map.get(uses, c, []), fn {p, lex} -> lex != "" and String.trim_leading(p || "", "::") == Enum.join(prefix, "::") end)
      end)
    else
      _ -> false
    end
  end

  defp method_requires(%{"type" => "def_node", "body" => b}, _), do: method_requires(b, true)

  defp method_requires(%{} = n, within) do
    own = if within, do: (case required(n) do {_, name} -> [name]; _ -> [] end), else: []
    own ++ Enum.flat_map(Map.values(n), &method_requires(&1, within))
  end

  defp method_requires(l, within) when is_list(l), do: Enum.flat_map(l, &method_requires(&1, within))
  defp method_requires(_, _), do: []

  defp defined_names(%{"type" => t, "constant_path" => cp} = n, path) when t in ["class_node", "module_node"] do
    path = path ++ [RuBEAM.Compiler.Namespaces.path_name(cp) || "?"]
    [Enum.join(path, "::") | Enum.flat_map((n["body"] || %{})["body"] || [], &defined_names(&1, path))]
  end

  defp defined_names(_, _), do: []

  defp expand_one(st, file, load_path, seen) do
      st = st0 = only_file(st, file)

      case required(st) do
        nil ->
          # requires nested in module bodies, conditionals or methods load first
          case take_nested_requires(st) do
            {st, []} ->
              {[st], seen}

            {st, reqs} ->
              {later, reqs} = Enum.split_with(reqs, &needs_first?(&1, st0, file, load_path))
              {loaded, seen} = expand_stmts(reqs, file, load_path, seen)
              {after_it, seen} = expand_stmts(later, file, load_path, seen)
              {loaded ++ [st | after_it], seen}
          end

        {kind, name} ->
          case resolve(kind, name, file, load_path) do
            :builtin ->
              {[], seen}

            :views ->
              if MapSet.member?(seen, "rubeam/views"),
                do: {[], seen},
                else: (
                  # (the templates' methods, in a reopening of ActionView::Base, go at the
                  # end with the helpers: here, required from template.rb, that reopening
                  # would load Base, whose :action_view hooks need LookupContext, which
                  # may be the file being loaded)
                  [base | table] = RuBEAM.Views.stmts(Process.get(:rubeam_views, []), RuBEAM.Views.gem_dirs(load_path))
                  Process.put(:rubeam_views_base, base)
                  expand_stmts(table, file, load_path, MapSet.put(seen, "rubeam/views")))

            {:shim, src} ->
              key = "shim:" <> name

              if MapSet.member?(seen, key),
                do: {[], seen},
                else: expand_stmts(shim_body(src, name), file, load_path, MapSet.put(seen, key))

            path when is_map_key(st, "__optional") and is_binary(path) ->
              if loadable?(path, load_path),
                do: expand_path(path, load_path, seen),
                else: {[], seen}

            nil when is_map_key(st, "__optional") ->
              # a conditional require of a file that doesn't exist here: skipped
              {[], seen}

            nil ->
              message = "#{file}:#{st["line"]}: cannot load such file -- #{name} (LoadError)#{RuBEAM.Gemfile.why(with_ext(name), glob_gem_file(with_ext(name)), gem_dirs())}"
              # RUBEAM_DEBUG_MISSING=1: every file that can't be loaded, in one run
              if System.get_env("RUBEAM_DEBUG_MISSING"), do: IO.puts(:stderr, "[missing] " <> message), else: raise(Error, message: message)
              {[], seen}

            path ->
              expand_path(path, load_path, seen)
          end
      end
  end

  defp expand_path(path, load_path, seen) do
    if MapSet.member?(seen, path) do
      {[], seen}
    else
      # RUBEAM_DEBUG_REQUIRE=console/logger: which file made the program load this one
      chain = Process.get(:rubeam_required_by, [])
      asked = System.get_env("RUBEAM_DEBUG_REQUIRE")
      if asked && String.contains?(path, asked), do: IO.puts(:stderr, "[require] " <> Enum.join([path | chain], "\n    from "))
      Process.put(:rubeam_required_by, [path | chain])
      {replacement, appended} = RuBEAM.Native.patch(path)
      # `#: (Integer) -> String` comments are checked in the program's own code; a
      # library's are documentation (Rails has them, and its tests don't run them)
      opts = [offset: line_offset(path), signatures: not library?(path, load_path)]
      stmts = (replacement || RuBEAM.Cache.read_source!(path)) |> parse(path, opts) |> body()
      # (the appended code's lines are its own file's, not the gem file's: its
      # RBS comments are read from it, and its errors point at it)
      patch_opts = Keyword.put(opts, :offset, line_offset(path <> @patch_suffix))
      stmts = if appended, do: stmts ++ (appended |> Parser.parse!(path <> @patch_suffix, patch_opts) |> body() |> mark_patch()), else: stmts
      stmts = rouge_lexers(stmts, path)
      {stmts, seen} = stmts |> Enum.map(&chosen_require/1) |> expand_file(path, load_path, MapSet.put(seen, path))
      # (where the file starts and ends, with what it requires, while autoloads are placed: see move)
      Process.put(:rubeam_required_by, chain)
      {[file_mark(:from, path) | stmts] ++ [file_mark(:to, path)], seen}
    end
  end

  defp file_mark(which, path), do: %{"type" => "nil_node", "line" => 1, "__file" => {which, path}}

  # `return unless defined?(Puma::Server)` at the top of a file: decided when the
  # lines before it have loaded
  defp expand_file(stmts, path, load_path, seen) do
    case Enum.split_while(stmts, &(file_return(&1) == nil)) do
      {_, []} ->
        expand_stmts(stmts, path, load_path, seen)

      {before, [st | rest]} ->
        {loaded, seen} = expand_stmts(before, path, load_path, seen)

        case file_return(st) do
          :always -> {loaded, seen}
          {type, pred} ->
            case decided(pred) do
              nil ->
                message = "#{path}:#{elem(decode_line(st["line"]), 1)}: `return` at the top of a file: whether it returns must be known when compiling (`defined?(X)`, RUBY_VERSION)"
                if System.get_env("RUBEAM_DEBUG_MISSING"), do: (IO.puts(:stderr, "[missing] " <> message); {loaded, seen}), else: raise(Error, message: message)
              v when v == (type == "if_node") -> {loaded, seen}
              _ -> (fn {more, seen} -> {loaded ++ more, seen} end).(expand_file(rest, path, load_path, seen))
            end
        end
    end
  end

  defp file_return(%{"type" => "return_node"}), do: :always
  defp file_return(%{"type" => t, "predicate" => p, "statements" => %{"body" => [%{"type" => "return_node"}]}} = n) when t in ["if_node", "unless_node"],
    do: if(n["subsequent"] == nil and n["else_clause"] == nil, do: {t, p})
  defp file_return(_), do: nil

  # a shim's statements. Its lines aren't tagged with a file, so the classes in it are
  # noted by name: they're no classes of the program's own (Compiler.own_classes)
  defp shim_body(src, name) do
    stmts = body(Parser.parse_string!(src, "shim:" <> name))
    Process.put(:rubeam_shim_classes, class_names(stmts, "", Process.get(:rubeam_shim_classes, MapSet.new())))
    Process.put(:rubeam_shim_methods, shim_methods(stmts, "", Process.get(:rubeam_shim_methods, MapSet.new())))
    stmts
  end

  # {class, name} of each method it defines, ".x" for a class's own: any other one of a shim's class
  # is the main file's, whose lines have no file either (Compiler.own_methods)
  defp shim_methods(nodes, in_, acc) when is_list(nodes), do: Enum.reduce(nodes, acc, &shim_methods(&1, in_, &2))

  defp shim_methods(%{"type" => t, "constant_path" => p} = n, in_, acc) when t in ["class_node", "module_node"],
    do: shim_methods(n["body"], in_ <> (RuBEAM.Compiler.Namespaces.path_name(p) || "?") <> "::", acc)

  defp shim_methods(%{"type" => "def_node", "name" => n}, in_, acc), do: shim_names([n, "." <> n], in_, acc)

  defp shim_methods(%{"type" => "call_node", "name" => k, "arguments" => %{"arguments" => args}}, in_, acc)
       when k in ~w[attr attr_reader attr_writer attr_accessor alias_method define_method],
       do: for(%{"type" => "symbol_node", "unescaped" => n} <- args, m <- [n, n <> "=", "." <> n, "." <> n <> "="], do: m) |> shim_names(in_, acc)

  defp shim_methods(%{"type" => "alias_method_node", "new_name" => %{"unescaped" => n}}, in_, acc), do: shim_names([n, "." <> n], in_, acc)
  defp shim_methods(%{} = n, in_, acc), do: n |> Map.values() |> shim_methods(in_, acc)
  defp shim_methods(_, _, acc), do: acc

  defp shim_names(names, in_, acc) do
    c = if in_ == "", do: "Object", else: String.replace_suffix(in_, "::", "")
    for n <- names, into: acc, do: {c, n}
  end

  defp class_names(stmts, in_, acc) do
    Enum.reduce(stmts, acc, fn
      %{"type" => t, "constant_path" => p} = n, acc when t in ["class_node", "module_node"] ->
        name = in_ <> (RuBEAM.Compiler.Namespaces.path_name(p) || "?")
        class_names((n["body"] || %{})["body"] || [], name <> "::", MapSet.put(acc, name))

      _, acc ->
        acc
    end)
  end

  @doc "is this line of a gem or of a load path's file"
  def library_line?(l) do
    case is_integer(l) and decode_line(l) do
      {file, _} when is_binary(file) -> library?(file, Process.get(:rubeam_load_path, []))
      _ -> false
    end
  end

  @doc "is it the application's: not a library's, nor one of shims/, whose lines name no file, as the first file's don't"
  def app_node?(%{"__entry" => true}), do: true

  def app_node?(%{"line" => l}) do
    case is_integer(l) and decode_line(l) do
      {file, _} when is_binary(file) -> not library?(file, Process.get(:rubeam_load_path, []))
      _ -> false
    end
  end

  defp mark_entry(%{"type" => t} = n) when t in ["def_node", "call_node", "class_node", "module_node"], do: n |> marked_entry() |> Map.put("__entry", true)
  defp mark_entry(%{} = n) when not is_struct(n), do: marked_entry(n)
  defp mark_entry(l) when is_list(l), do: Enum.map(l, &mark_entry/1)
  defp mark_entry(x), do: x

  defp marked_entry(n), do: Map.new(n, fn {k, v} -> {k, if(is_map(v) or is_list(v), do: mark_entry(v), else: v)} end)

  defp library?(path, load_path), do: Enum.any?(load_path, &String.starts_with?(path, Path.expand(&1) <> "/")) or String.contains?(path, "/gems/") or
      # (Ruby's standard library, found without being on the load path)
      ((dir = :persistent_term.get(:rubeam_ruby_lib, nil)) not in [nil, :unset] and String.starts_with?(path, dir <> "/"))

  # defs in a patch's appended code replace the gem's (see Namespaces.merge_classes)
  defp mark_patch(%{"type" => "def_node"} = d), do: Map.put(d, "__patch", true)
  defp mark_patch(%{} = n), do: Map.new(n, fn {k, v} -> {k, mark_patch(v)} end)
  defp mark_patch(list) when is_list(list), do: Enum.map(list, &mark_patch/1)
  defp mark_patch(other), do: other

  # Lines of required files are tagged with the file: line + index * 1_000_000
  # (the main file is index 0). Everything downstream (stack frames, statement
  # markers, compile errors) carries the tag for free; error reports decode it.
  @line_unit 1_000_000
  # (files)
  @big_program 200

  @doc "parse options for a file of the program that isn't required (a template)"
  def file_opts(path), do: [offset: line_offset(path), signatures: false]

  defp line_offset(path) do
    files = files()

    {idx, files} =
      case Map.fetch(files, path) do
        {:ok, i} -> {i, files}
        :error -> (i = new_index(path, files); {i, files |> Map.put(path, i) |> Map.put(i, path)})
      end

    Process.put(:rubeam_files, files)
    # a big program is all alive until it's compiled: with room to grow, it
    # isn't copied by a collection every few files
    if div(map_size(files), 2) == @big_program, do: Process.flag(:min_heap_size, 40_000_000)
    idx * @line_unit
  end

  # Numbered as they're loaded; in a quick compile by the path, as a line's number is in the
  # code of its class, which another program that loads other files too is to share
  defp new_index(path, files) do
    if RuBEAM.Compiler.quick?(),
      do: (:erlang.phash2(path, 100_000_000) + 1) |> Stream.iterate(&(&1 + 1)) |> Enum.find(&(not is_map_key(files, &1))),
      else: div(map_size(files), 2) + 1
  end

  # the table of files: this process's own while it loads a program, then
  # everybody's (each change of a persistent term scans every process's heap)
  defp files, do: Process.get(:rubeam_files) || :persistent_term.get(:rubeam_files, %{})

  @doc "Is a feature (`require`'s name: \"active_support/all\") one of the program's files?"
  def loaded?(name) do
    base = String.replace_suffix(name, ".rb", "")
    suffix = "/" <> base <> ".rb"

    # (one of shims/: under the name it's required by)
    is_map_key(files(), "shim:" <> base) or
      (not String.starts_with?(name, ".") and Enum.any?(Map.values(files()), &(is_binary(&1) and String.ends_with?(&1, suffix))))
  end

  @doc "Is the file at this path one of the program's?"
  def loaded_path?(path), do: is_map_key(files(), with_ext(path))

  @doc "The gem file a file of decode_line names (a patch's appended code has its own name)"
  def gem_file(file), do: String.replace_suffix(file, @patch_suffix, "")

  @doc "The source a file of decode_line names was parsed from: a patch's, if it has one"
  def source(file) do
    if String.ends_with?(file, @patch_suffix) do
      case RuBEAM.Native.patch(gem_file(file)) do
        {_, appended} when is_binary(appended) -> {:ok, appended}
        _ -> {:error, :enoent}
      end
    else
      case RuBEAM.Native.patch(file) do
        {replacement, _} when is_binary(replacement) -> {:ok, replacement}
        _ -> File.read(file)
      end
    end
  end

  @doc "A tagged line -> {file or nil for the main file, line}"
  def decode_line(l) when is_integer(l) and l >= @line_unit do
    {Map.get(files(), div(l, @line_unit)), rem(l, @line_unit)}
  end

  def decode_line(l), do: {nil, l}

  @doc "\"label:line\" for a (possibly tagged) line"
  def location(label, l) do
    case decode_line(l) do
      {nil, line} -> "#{label}:#{line}"
      {file, line} -> "#{file}:#{line}"
    end
  end

  @doc "Rewrites `(line N)` mentions in a message to file:line"
  def locate_lines(msg) do
    Regex.replace(~r/\(line (\d+)\)/, msg, fn whole, n ->
      case decode_line(String.to_integer(n)) do
        {nil, _} -> whole
        {file, line} -> "(#{file}:#{line})"
      end
    end)
  end

  # `autoload :Const, "path"` (Rack declares most of itself this way) in a closed
  # world: the file is loaded at compile time when the program mentions Const
  # anywhere, repeated until nothing new is needed. It's spliced in after the
  # top-level statement that declared it, which is where Ruby's lazy load would
  # find its enclosing module already defined. Unused autoloads cost nothing.
  defp autoloads(stmts, file, load_path, seen) do
    {stmts, decls} = take_autoloads(stmts)

    if decls == [] do
      {stmts, seen}
    else
      autoload_fix(stmts, decls, %{}, file, load_path, seen, mentioned_consts(stmts, {%{}, %{}}), main_uses(stmts))
    end
  end

  # decls: [{top_index, const, path}]; ends: %{top_index => where the next file
  # autoloaded by that statement goes}, so files load in the order they're
  # pulled in (a file required by an earlier one stays before it)
  # mentioned: every constant name the statements mention, kept up to date as
  # files are spliced in (rescanning the program per declaration was quadratic)
  # forced: [{decl, position}] — autoloads a spliced file's load-time code
  # uses (`include AutosaveAssociation` in class Base, whose `included` block
  # reads Builder::Association.extensions): Ruby loads those lazily the moment
  # they're used, so they go right before the file, ahead of everything else
  defp autoload_fix(stmts, decls, ends, file, load_path, seen, mentioned, forced)

  # what a file uses, looked at again after loading some of it: `A::B::C` is
  # found once the file of A has declared where B::C is
  defp autoload_fix(stmts, decls, ends, file, load_path, seen, mentioned, [{:uses, uses, pos} | forced]) do
    case load_deps(uses, decls, pos, file, load_path, seen, elem(mentioned, 1), stmts) do
      [] -> autoload_fix(stmts, decls, ends, file, load_path, seen, mentioned, forced)
      deps -> autoload_fix(stmts, decls, ends, file, load_path, seen, mentioned, deps ++ [{:uses, uses, pos} | forced])
    end
  end

  # A file used here that a `require` further down loaded (jbuilder's `require
  # "action_dispatch/http/mime_type"`, after request.rb): Ruby would autoload it
  # here, and that require would find it loaded. It moves up, with what it requires
  defp autoload_fix(stmts, decls, ends, file, load_path, seen, mentioned, [{:move, path, at} | forced]) do
    case extents(stmts)[path] do
      {s, e} when s >= at ->
        n = e - s + 1
        {before, rest} = Enum.split(stmts, at)
        {between, rest} = Enum.split(rest, s - at)
        {moved, rest} = Enum.split(rest, n)
        Process.delete(:rubeam_extents)

        to = fn
          i when i < at or i > e -> i
          i when i >= s -> at + i - s
          i -> i + n
        end

        # (an end is the position after)
        past = fn i -> if i <= at or i > e + 1, do: i, else: to.(i - 1) + 1 end
        decls = Enum.map(decls, fn {i, c, p} -> {to.(i), c, p} end)
        ends = Map.new(ends, fn {k, i} -> {to.(k), past.(i)} end)
        forced = Enum.map(forced, fn
          {:uses, uses, i} -> {:uses, uses, to.(i)}
          {:move, p, i} -> {:move, p, to.(i)}
          {{i, c, p}, pos} -> {{to.(i), c, p}, to.(pos)}
        end)

        autoload_fix(before ++ moved ++ between ++ rest, decls, ends, file, load_path, seen, mentioned, statement_uses(moved, at) ++ forced)

      _ ->
        autoload_fix(stmts, decls, ends, file, load_path, seen, mentioned, forced)
    end
  end

  defp autoload_fix(stmts, decls, ends, file, load_path, seen, mentioned, [{{_, _, name} = d, pos} | forced]) do
    path = cached_resolve(name, file, load_path)

    if path == nil or MapSet.member?(seen, seen_key(path, name)) or unloadable(elem(d, 1), name, path, load_path),
      do: autoload_fix(stmts, decls, ends, file, load_path, if(is_binary(path), do: MapSet.put(seen, path), else: seen), mentioned, forced),
      else: splice(stmts, decls, ends, file, load_path, seen, mentioned, forced, d, path, pos, true)
  end

  defp autoload_fix(stmts, decls, ends, file, load_path, seen, mentioned, []) do
    # (the first one only, and the cheap tests first: this runs for every file
    # spliced in, over every declaration)
    pending =
      Enum.find_value(decls, fn {_idx, const, name} = d ->
        path = cached_resolve(name, file, load_path)
        if path != nil and not MapSet.member?(seen, seen_key(path, name)) and mentioned?(mentioned, const, name), do: {d, path}
      end)

    case pending do
      nil -> {stmts, seen}
      {{idx, const, name} = d, path} ->
        cond do
          defined_before?(stmts, d) -> autoload_fix(stmts, List.delete(decls, d), ends, file, load_path, seen, mentioned, [])
          unloadable(const, name, path, load_path) -> autoload_fix(stmts, decls, ends, file, load_path, MapSet.put(seen, path), mentioned, [])
          true -> splice(stmts, decls, ends, file, load_path, seen, mentioned, [], d, path, Map.get(ends, idx, idx + 1), false)
        end
    end
  end

  # An autoload of a constant that's there already is none: `autoload :I18n, "active_support/i18n"`
  # after `require "i18n"` (Bundler.require does that). At the top level, of one that a class, a module
  # or an assignment there made, not one made in a condition
  defp defined_before?(stmts, {idx, const, name}) do
    # (`Bank::Auth` isn't there for a class Auth at the top)
    MapSet.member?(Process.get(:rubeam_top_autoloads, MapSet.new()), {const, name}) and "" in Process.get({:rubeam_autoload_in, const, name}, [""]) and
      stmts |> Enum.take(idx) |> Enum.any?(&defines?(&1, const))
  end

  defp defines?(%{"type" => t, "constant_path" => path}, const) when t in ["module_node", "class_node"], do: RuBEAM.Compiler.Namespaces.path_name(path) == const
  defp defines?(%{"type" => "constant_write_node", "name" => name}, const), do: name == const
  defp defines?(_, _), do: false

  defp splice(stmts, decls, ends, file, load_path, seen, mentioned, forced, {idx, _const, name}, path, at, forced?) do
    seen0 = seen
    Process.delete(:rubeam_extents)

    {loaded, seen} =
      case path do
        {:shim, src} -> expand_stmts(shim_body(src, name), file, load_path, MapSet.put(seen, "shim:" <> name))
        path -> expand_stmts([require_node(path)], file, load_path, seen)
      end

    {loaded, more} = take_autoloads(loaded)
    # what this file brought in, to find later where it went
    loaded = loaded ++ [%{"type" => "nil_node", "line" => 1, "__files" => {MapSet.difference(seen, seen0)}}]
    declared_at = at
    at = if forced?, do: at, else: after_used(load_time_uses(loaded), stmts, decls, at, file, load_path, seen0, elem(mentioned, 1))
    {before, rest} = Enum.split(stmts, at)
    n = length(loaded)
    # everything after the insertion point moves down by n
    shift = fn decls -> Enum.map(decls, fn {i, c, p} -> {if(i >= at, do: i + n, else: i), c, p} end) end
    more = Enum.map(more, fn {i, c, p} -> {at + i, c, p} end)

    ends =
      Map.new(ends, fn {k, e} -> {if(k >= at, do: k + n, else: k), if(e > at or (e == at and k != idx), do: e + n, else: e)} end)

    # a normal splice: the declaring statement's next file goes after this one
    ends = if forced? or at != declared_at, do: ends, else: Map.put(ends, idx, at + n)
    decls = shift.(decls) ++ more
    forced =
      Enum.map(forced, fn
        # (right before the file that uses it: after what was just put there)
        {:uses, uses, pos} -> {:uses, uses, if(pos >= at, do: pos + n, else: pos)}
        {:move, p, pos} -> {:move, p, if(pos >= at, do: pos + n, else: pos)}
        {{i, c, p}, pos} -> {{if(i >= at, do: i + n, else: i), c, p}, if(pos > at, do: pos + n, else: pos)}
      end)

    # declared earlier and used by these files as they load
    forced = statement_uses(loaded, at) ++ forced

    autoload_fix(before ++ loaded ++ rest, decls, ends, file, load_path, seen, mentioned_consts(loaded, mentioned), forced)
  end

  # A file mentioned only by code that runs later goes where it's declared, but
  # after the files it uses as it loads, when those are loaded already (Request
  # needs Mime, which a controller's file further down required)
  defp after_used(uses, stmts, decls, at, file, load_path, seen, anc) do
    {used, _} = used_loaded(uses, decls, file, load_path, seen, anc, MapSet.new())

    if MapSet.size(used) == 0 do
      at
    else
      stmts
      |> Enum.with_index()
      |> Enum.drop(at)
      |> Enum.reduce(at, fn
        {%{"__files" => {fs}}, i}, at -> if MapSet.disjoint?(fs, used), do: at, else: i + 1
        _, at -> at
      end)
    end
  end

  # the loaded files that `uses` needs: directly, and through files it uses that
  # aren't loaded yet, which will be forced in right before it (ParamError's
  # superclass is in parameters.rb, whose `Mime[:json]` needs the types that a
  # controller's file further down registered)
  defp used_loaded(uses, decls, file, load_path, seen, anc, visited) do
    Enum.reduce(decls, {MapSet.new(), visited}, fn {_, c, p}, {acc, visited} ->
      with ms when ms != nil <- uses[c],
           owners = Process.get({:rubeam_autoload_in, c, p}, [""]),
           true <- Enum.any?(ms, fn {prefix, lex} -> Enum.any?(owners, &means?(&1, prefix, lex, anc)) end),
           path when path != nil <- cached_resolve(p, file, load_path),
           key = seen_key(path, p),
           false <- MapSet.member?(visited, key) do
        cond do
          MapSet.member?(seen, key) ->
            {MapSet.put(acc, key), visited}

          is_binary(path) ->
            {sub, visited} = used_loaded(file_uses(path), decls, file, load_path, seen, anc, MapSet.put(visited, key))
            {MapSet.union(acc, sub), visited}

          true ->
            {acc, visited}
        end
      else
        _ -> {acc, visited}
      end
    end)
  end

  # what a file not loaded yet uses as it loads (parsed once more, untagged)
  defp file_uses(path) do
    case Process.get({:rubeam_file_uses, path}) do
      nil ->
        {replacement, appended} = RuBEAM.Native.patch(path)
        src = (replacement || RuBEAM.Cache.read_source!(path)) <> "\n" <> (appended || "")
        uses = try do
          src |> Parser.parse!(path, signatures: false) |> body() |> load_time_uses()
        rescue
          _ -> %{}
        end

        Process.put({:rubeam_file_uses, path}, uses)
        uses

      uses ->
        uses
    end
  end

  # const -> [{what's written before it, the module it's written in}]
  defp load_time_uses(stmts) do
    for {name, lex} <- load_time_consts(stmts, []), reduce: %{} do
      acc ->
        name |> const_prefixes() |> Enum.reduce(acc, fn full, acc ->
          {c, prefix} = full |> String.split("::") |> List.pop_at(-1)
          use = if prefix == [], do: {nil, lex}, else: {Enum.join(prefix, "::"), lex}
          Map.update(acc, c, MapSet.new([use]), &MapSet.put(&1, use))
        end)
    end
  end

  # what each statement uses as it runs goes right before it, as Ruby's
  # autoload does: the file may have required what declares it just above
  defp statement_uses(stmts, at) do
    for {st, j} <- Enum.with_index(stmts, at), uses = load_time_uses([st]), uses != %{}, do: {:uses, uses, j}
  end

  # The program's own statements: one that names a library (`ActiveJob`) needs
  # what the later ones name of it too. A method it calls may use that already,
  # which can't be seen from here: `AddJob.perform_later` reads
  # ActiveJob::Arguments, which a line further down names. (Every one, not only
  # the first, which may come before the autoloads are declared: load_deps takes
  # those declared above the statement, and not loaded yet.) One that runs a
  # class of the program (`NotesController.action(:index).call(env)`) may need
  # whatever library they name: ActionView, rendering
  defp main_uses(stmts) do
    # (those only its own file defines: not a reopened String, or `module Rails`)
    all = class_names(stmts)
    own = for {n, k} <- Process.get(:rubeam_main_classes, %{}), all[n] == k, into: MapSet.new(), do: n

    uses =
      for {:uses, u, j} <- statement_uses(stmts, 0), st = Enum.at(stmts, j) do
        runs? = st["type"] not in ["class_node", "module_node", "def_node"] and Enum.any?(Map.keys(u), &(&1 in own))
        {u, j, own_statement?(st) and if(runs?, do: :runs, else: true)}
      end

    # (from the end: what the statements after this one name)
    {all, _} =
      uses
      |> Enum.reverse()
      |> Enum.map_reduce(%{}, fn
        {u, j, false}, later -> {{:uses, u, j}, later}
        {u, j, :runs}, later -> {{:uses, merge_uses(u, later), j}, merge_uses(u, later)}
        {u, j, true}, later -> {{:uses, merge_uses(u, of_roots(later, roots(u))), j}, merge_uses(u, later)}
      end)

    Enum.reverse(all)
  end

  defp class_names(stmts), do: for(%{"type" => t, "name" => n} when t in ["class_node", "module_node"] <- stmts, do: n) |> Enum.frequencies()

  defp merge_uses(a, b), do: Map.merge(a, b, fn _, x, y -> MapSet.union(x, y) end)

  defp own_statement?(st), do: is_integer(st["line"]) and st["line"] < @line_unit

  defp roots(uses), do: for({c, ms} <- uses, {prefix, _} <- ms, into: MapSet.new(), do: use_root(c, prefix))

  defp of_roots(uses, roots) do
    for {c, ms} <- uses, ms = MapSet.filter(ms, fn {prefix, _} -> MapSet.member?(roots, use_root(c, prefix)) end), MapSet.size(ms) > 0, into: %{}, do: {c, ms}
  end

  defp use_root(c, nil), do: c
  defp use_root(_, prefix), do: prefix |> String.split("::", trim: true) |> hd()

  # A::B::C -> A, A::B, A::B::C
  defp const_prefixes("::" <> name), do: const_prefixes(name)
  defp const_prefixes(name), do: name |> String.split("::") |> Enum.scan(&(&2 <> "::" <> &1))

  defp load_deps(uses, decls, at, file, load_path, seen, anc, stmts) do
    root = Process.get(:rubeam_app_root)
    # (a gem's `Message` is never the application's app/models/message.rb)
    {from, _} = if root, do: stmts |> Enum.at(at, %{}) |> Map.get("line") |> decode_line(), else: {nil, nil}
    gem? = is_binary(from) and not String.starts_with?(from, root)

    for {i, c, p} = d <- decls,
        not (gem? and String.starts_with?(p, root)),
        # `autoload :Mime, "action_dispatch/http/mime_type"` at the top level
        # needs no module around it, so it may even be declared further down
        is_map_key(uses, c),
        top? <- [MapSet.member?(Process.get(:rubeam_top_autoloads, MapSet.new()), {c, p})],
        i < at or top?,
        owners = Process.get({:rubeam_autoload_in, c, p}, [""]),
        Enum.any?(Map.get(uses, c, []), fn {prefix, lex} -> Enum.any?(owners, &means?(&1, prefix, lex, anc)) end),
        dpath = cached_resolve(p, file, load_path), dpath != nil,
        # (`<- […]`: a false on its own would leave the declaration out)
        loaded? <- [MapSet.member?(seen, seen_key(dpath, p))],
        not loaded? or loaded_after?(stmts, dpath, at),
        # (nor is one declared further down what defines the constant here)
        not defined_before?(stmts, {if(i > at, do: at + 1, else: at), c, p}) do
      if loaded?, do: {:move, dpath, at}, else: {d, at}
    end
  end

  defp loaded_after?(stmts, path, at) do
    case extents(stmts) do
      %{^path => {s, _}} -> s >= at
      _ -> false
    end
  end

  # path -> {first, last} position of what its require loaded (kept until files move)
  defp extents(stmts) do
    with nil <- Process.get(:rubeam_extents) do
      ext =
        stmts
        |> Enum.with_index()
        |> Enum.reduce(%{}, fn
          {%{"__file" => {:from, path}}, i}, acc -> Map.put(acc, path, {i, i})
          {%{"__file" => {:to, path}}, i}, acc -> Map.update!(acc, path, &{elem(&1, 0), i})
          _, acc -> acc
        end)

      Process.put(:rubeam_extents, ext)
      ext
    end
  end

  # constants named by code run as the file loads: not method bodies, lambdas
  # (`if: -> { … }`), nor `ActiveSupport.on_load` blocks (run later)
  defp load_time_consts(n, acc, lex \\ "")
  defp load_time_consts(%{"type" => t}, acc, _) when t in ["def_node", "lambda_node"], do: acc
  # (but `run_load_hooks(:action_view, self)` runs the blocks registered before
  # it, there and then: what they name, the file that runs them uses as it loads.
  # Base needs LookupContext loaded first, for action_dispatch.rb's block)
  defp load_time_consts(%{"type" => "call_node", "name" => "on_load"} = c, acc, lex) do
    with %{"arguments" => [%{"type" => "symbol_node", "unescaped" => hook} | _]} <- c["arguments"],
         %{} = blk <- c["block"] do
      key = {:rubeam_hook_consts, hook}
      # (a hook within it may have run already, and its block runs at once too:
      # Active Job's railtie names its serializers in :active_job's :action_controller)
      Process.put(key, Enum.uniq(load_time_consts(blk, [], lex) ++ load_time_consts(ran_hooks(blk), [], lex) ++ Process.get(key, [])))
    end

    load_time_consts([c["receiver"], c["arguments"]], acc, lex)
  end

  # (LookupContext.register_detail keeps its block for each new context: its
  # `ActionView::Base.default_formats` isn't read as lookup_context.rb loads)
  defp load_time_consts(%{"type" => "call_node", "name" => "register_detail"} = c, acc, lex),
    do: load_time_consts([c["receiver"], c["arguments"]], acc, lex)

  defp load_time_consts(%{"type" => "call_node", "name" => "run_load_hooks",
                          "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => hook} | _]}} = c, acc, lex),
    do: load_time_consts([c["receiver"], c["arguments"]], Process.get({:rubeam_hook_consts, hook}, []) ++ acc, lex)

  # what a definition names is in the module around it: `module Tests` in
  # ActiveModel::Lint isn't I18n's
  defp load_time_consts(%{"type" => t, "constant_path" => cp} = n, acc, lex) when t in ["class_node", "module_node"] do
    case RuBEAM.Compiler.Namespaces.path_name(cp) do
      nil ->
        load_time_consts(Map.delete(n, "type"), acc, lex)

      name ->
        full = if lex == "" or String.starts_with?(name, "::"), do: name, else: lex <> "::" <> name
        acc = load_time_consts(n["superclass"], [{full, ""} | acc], lex)
        load_time_consts(n["body"], acc, full)
    end
  end

  defp load_time_consts(%{"type" => t} = n, acc, lex) when t in ["constant_read_node", "constant_path_node"] do
    case RuBEAM.Compiler.Namespaces.path_name(n) do
      nil -> load_time_consts(Map.delete(n, "type"), acc, lex)
      name -> [{name, lex} | acc]
    end
  end

  defp load_time_consts(%{} = node, acc, lex), do: Enum.reduce(node, acc, fn {_, v}, acc -> load_time_consts(v, acc, lex) end)
  defp load_time_consts(list, acc, lex) when is_list(list), do: Enum.reduce(list, acc, &load_time_consts(&1, &2, lex))
  defp load_time_consts(_, acc, _), do: acc

  # the same code, its `on_load` blocks as if run there
  defp ran_hooks(%{"type" => "call_node", "name" => "on_load"} = c), do: ran_hooks(%{c | "name" => "__ran"})
  defp ran_hooks(%{} = n), do: Map.new(n, fn {k, v} -> {k, ran_hooks(v)} end)
  defp ran_hooks(l) when is_list(l), do: Enum.map(l, &ran_hooks/1)
  defp ran_hooks(x), do: x

  defp seen_key({:shim, _}, name), do: "shim:" <> name
  defp seen_key(path, _), do: path

  defp require_node(path) do
    %{"type" => "call_node", "receiver" => nil, "name" => "require_relative", "block" => nil, "line" => 1,
      "arguments" => %{"type" => "arguments_node", "arguments" => [%{"type" => "string_node", "unescaped" => path}]}}
  end

  # removes autoload declarations (at any depth) -> {stmts, [{top_index, const, path}]}
  defp take_autoloads(stmts) do
    {stmts, decls} = taken_autoloads(stmts)

    # a gem's folders with no file of their own are modules, there when its main file has run
    Enum.reduce(Process.delete(:rubeam_gem_modules) || [], {stmts, decls}, fn {file, names}, {stmts, decls} ->
      {last, at} = stmts |> Enum.with_index() |> Enum.filter(fn {st, _} -> match?({^file, _}, decode_line(st["line"])) end) |> List.last()
      made = names |> Enum.map_join("\n", &"module #{&1}; end") |> Parser.parse_string!(file) |> body() |> Enum.map(&at_line(&1, last["line"]))
      {before, rest} = Enum.split(stmts, at + 1)
      {before ++ made ++ rest, Enum.map(decls, fn {i, c, p} -> {if(i > at, do: i + length(made), else: i), c, p} end)}
    end)
  end

  defp at_line(%{} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, at_line(v, l)} end)
  defp at_line(list, l) when is_list(list), do: Enum.map(list, &at_line(&1, l))
  defp at_line(x, _), do: x

  # `path = Pathname.new(__dir__)`, then `autoload :Day, path.join("day")`: the path written out
  defp written_autoloads(stmts), do: stmts |> written_autoloads(%{}) |> elem(0)

  defp written_autoloads(stmts, vars) do
    Enum.map_reduce(stmts, vars, fn
      %{"type" => "local_variable_write_node", "name" => v, "value" => value} = st, vars ->
        {st, Map.put(vars, v, static_pathname(value, vars))}

      %{"type" => "call_node", "name" => "autoload", "arguments" => %{"arguments" => [c, %{"type" => t} = path]} = args} = st, vars when t != "string_node" ->
        case static_pathname(path, vars) do
          nil -> {st, vars}
          s -> {%{st | "arguments" => %{args | "arguments" => [c, %{"type" => "string_node", "unescaped" => s, "line" => st["line"]}]}}, vars}
        end

      %{"type" => t, "body" => %{"type" => "statements_node", "body" => b} = body} = st, vars when t in ["class_node", "module_node"] ->
        {%{st | "body" => %{body | "body" => written_autoloads(b)}}, vars}

      %{"type" => t} = st, vars when t in ["if_node", "unless_node"] ->
        case chosen(st) do
          stmts when is_list(stmts) ->
            {stmts, vars} = written_autoloads(stmts, vars)
            {%{"type" => "if_node", "line" => st["line"], "predicate" => %{"type" => "true_node", "line" => st["line"]}, "subsequent" => nil,
               "statements" => %{"type" => "statements_node", "line" => st["line"], "body" => stmts}}, vars}

          # by the environment: the condition is still asked when it runs, and only the branch it takes now has autoloads
          side when side in [:yes, :no] ->
            {st, yes, no} = branches(st, vars, side)
            {st, if(side == :yes, do: yes, else: no)}

          nil ->
            {st, yes, no} = branches(st, vars, :both)
            {st, Map.new(Map.merge(yes, no), fn {k, _} -> {k, if(yes[k] == no[k], do: yes[k])} end)}
        end

      # (nor after a `case`, a loop or a `begin`)
      st, vars ->
        {st, if(vars == %{}, do: vars, else: unknown(vars, RuBEAM.Locals.written(st, MapSet.new())))}
    end)
  end

  defp unknown(vars, written), do: Map.new(vars, fn {k, v} -> {k, if(MapSet.member?(written, k), do: nil, else: v)} end)

  # the statements that run, of a condition that's written as true or false; the side that does (:yes, :no), by the
  # environment; or nil
  defp chosen(%{"type" => t, "predicate" => p} = n) do
    {is, sure?} = case p do %{"type" => "true_node"} -> {true, true}; %{"type" => "false_node"} -> {false, true}; _ -> {environment_test(p), false} end

    cond do
      is == nil -> nil
      not sure? -> if is == (t == "if_node"), do: :yes, else: :no
      is == (t == "if_node") -> (n["statements"] || %{})["body"] || []
      true -> case n["subsequent"] || n["else_clause"] do nil -> []; %{"type" => "else_node"} = e -> (e["statements"] || %{})["body"] || []; elsif -> [elsif] end
    end
  end

  # both branches of a condition, and the variables after each. (side: the one whose autoloads count)
  defp branches(st, vars, side) do
    {yes, yes_vars} = branch(st["statements"], vars, side in [:yes, :both])
    other = if Map.has_key?(st, "else_clause"), do: "else_clause", else: "subsequent"
    {no, no_vars} = branch(st[other], vars, side in [:no, :both])
    {st |> Map.put("statements", yes) |> Map.put(other, no), yes_vars, no_vars}
  end

  defp branch(nil, vars, _), do: {nil, vars}
  defp branch(%{"type" => "else_node"} = n, vars, counts?), do: (({b, vars} = branch(n["statements"], vars, counts?)); {%{n | "statements" => b}, vars})

  defp branch(%{"type" => "statements_node", "body" => b} = n, vars, counts?) do
    {b, vars} = written_autoloads(if(counts?, do: b, else: no_autoloads(b)), vars)
    {%{n | "body" => b}, vars}
  end

  # (`elsif`: it stays one)
  defp branch(%{"type" => "if_node"} = n, vars, counts?) do
    case written_autoloads([if(counts?, do: n, else: no_autoloads(n))], vars) do
      {[%{"type" => "if_node"} = n], vars} -> {n, vars}
    end
  end

  defp no_autoloads(l) when is_list(l), do: l |> Enum.reject(&match?(%{"type" => "call_node", "name" => "autoload", "receiver" => nil}, &1)) |> Enum.map(&no_autoloads/1)
  defp no_autoloads(%{} = n), do: Map.new(n, fn {k, v} -> {k, no_autoloads(v)} end)
  defp no_autoloads(x), do: x

  # `require_relative ENV["X"] == "true" ? "a" : "b"`: by the environment it's compiled in
  defp chosen_require(%{"type" => "call_node", "name" => r, "receiver" => nil,
                        "arguments" => %{"arguments" => [%{"type" => "if_node", "predicate" => pred} = choice]} = args} = st)
       when r in ["require", "require_relative"] do
    branch = case environment_test(pred) do
      true -> choice["statements"]
      false -> choice["subsequent"]["statements"]
      nil -> nil
    end

    with %{"body" => [path]} <- branch, do: %{st | "arguments" => %{args | "arguments" => [path]}}, else: (_ -> st)
  end

  defp chosen_require(st), do: st

  # `load_lexer "html.rb"` in rouge's lexers (its own `load`, once for each file)
  defp rouge_lexers(stmts, path), do: if(String.contains?(path, "/rouge/lexers/"), do: lexers_required(stmts), else: stmts)

  defp lexers_required(%{"type" => "call_node", "receiver" => nil, "name" => "load_lexer", "block" => nil,
                         "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => name} = s]} = args} = c),
       do: %{c | "name" => "require", "arguments" => %{args | "arguments" => [%{s | "unescaped" => "rouge/lexers/" <> name}]}}

  defp lexers_required(%{} = n), do: Map.new(n, fn {k, v} -> {k, lexers_required(v)} end)
  defp lexers_required(l) when is_list(l), do: Enum.map(l, &lexers_required/1)
  defp lexers_required(x), do: x

  defp environment_test(%{"type" => "call_node", "name" => op, "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => v}]},
                          "receiver" => %{"type" => "call_node", "name" => "[]", "receiver" => %{"type" => "constant_read_node", "name" => "ENV"},
                                          "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => name}]}}})
       when op in ["==", "!="] do
    # (kept with the cached program, which another value isn't for: RuBEAM.Cache)
    Process.put(:rubeam_env_asked, Map.put(Process.get(:rubeam_env_asked, %{}), name, System.get_env(name)))
    (System.get_env(name) == v) == (op == "==")
  end

  defp environment_test(_), do: nil

  defp static_pathname(%{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "constant_read_node", "name" => "Pathname"},
                         "arguments" => %{"arguments" => [arg]}}, vars), do: static_pathname(arg, vars)

  defp static_pathname(%{"type" => "call_node", "name" => n, "receiver" => %{"type" => rt} = r, "arguments" => args} = node, vars)
       when n in ["join", "sub_ext", "parent", "dirname"] and rt != "constant_read_node" do
    args = Enum.map(args["arguments"] || [], &static_pathname(&1, vars))

    with dir when is_binary(dir) <- static_pathname(r, vars), true <- Enum.all?(args) do
      case {n, args} do
        {"join", _} -> Enum.reduce(args, dir, &Path.expand/2)
        {"sub_ext", [ext]} -> Path.rootname(dir) <> ext
        {n, []} when n in ["parent", "dirname"] -> Path.dirname(dir)
        _ -> nil
      end
    else
      _ -> static_string(node, vars, nil)
    end
  end

  defp static_pathname(node, vars), do: static_string(node, vars, nil)

  defp taken_autoloads(stmts) do
    stmts
    |> written_autoloads()
    |> Enum.with_index()
    |> Enum.map_reduce([], fn {st, i}, acc ->
      case autoload_decl(st, {[], nil, nil}) do
        # a top-level `autoload :I18n, "active_support/i18n"`
        {c, p} when is_binary(c) ->
          Process.put(:rubeam_top_autoloads, MapSet.put(Process.get(:rubeam_top_autoloads, MapSet.new()), {c, p}))
          {%{"type" => "nil_node", "line" => st["line"]}, acc ++ [{i, c, p}]}

        _ ->
          {stripped, found} = st |> engine_helpers() |> strip_autoloads([])
          {stripped, acc ++ for({c, p} <- Enum.reverse(found) ++ engine_files(st) ++ gem_files(st, stmts), do: {i, c, p})}
      end
    end)
  end

  # `class Engine < Rails::Engine` in a gem's lib: the files in the gem's app/*
  # and app/*/concerns, each declaring the constant its path names, as Zeitwerk
  # has it. Each opens the module it's in, so what uses one may be loaded before
  # the engine (ActionText::Content includes ContentHelper of app/helpers). The
  # application's, with its lib, as well.
  defp engine_files(%{"type" => "class_node", "superclass" => %{}} = n) do
    {_, dirs, acronyms} = app_dirs(n)
    for {dir, rel} <- dir_files(dirs), do: path_const(dir, rel, &camelize(&1, acronyms))
  end

  defp engine_files(%{"type" => t, "body" => %{"body" => stmts}}) when t in ["module_node", "class_node"] and is_list(stmts),
    do: Enum.flat_map(stmts, &engine_files/1)

  defp engine_files(_), do: []

  # the constant a file's path names -> {its last name, the file}
  defp path_const(dir, rel, name) do
    {mods, [c]} = rel |> String.split("/") |> Enum.map(name) |> Enum.split(-1)
    f = Path.join(dir, rel <> ".rb")
    Process.put({:rubeam_autoload_in, c, f}, [Enum.join(mods, "::")])
    Process.put(:rubeam_top_autoloads, MapSet.put(Process.get(:rubeam_top_autoloads, MapSet.new()), {c, f}))
    {c, f}
  end

  # `loader = Zeitwerk::Loader.for_gem` in a gem's main file: the files beside it
  # and below, but for those the loader is told to `ignore`, by the names it's told
  # to `inflect`.
  defp gem_files(%{"type" => t, "body" => %{"body" => inner}}, stmts) when t in ["module_node", "class_node"] and is_list(inner),
    do: Enum.flat_map(inner, &gem_files(&1, stmts))

  defp gem_files(%{"line" => line} = st, stmts) do
    with {loader, call} <- for_gem(st),
         {file, _} when is_binary(file) <- decode_line(line) do
      dir = Path.dirname(file)
      gem = Path.basename(file, ".rb")
      # (what's said to this loader, to the end of the file, but in methods)
      said = for s <- stmts, {^file, _} <- [decode_line(s["line"])], %{"type" => "call_node"} = c <- run_nodes(s), c != call, do: c
      loader? = &match?(%{"type" => t, "name" => ^loader} when t in ["local_variable_read_node", "constant_read_node", "instance_variable_read_node"], &1)

      ignored =
        for %{"name" => "ignore", "receiver" => r, "arguments" => %{"arguments" => args}} <- said, loader?.(r), a <- args,
            a <- (if a["type"] == "array_node", do: a["elements"], else: [a]), p = static_string(a, %{"__dir__" => dir}, nil), do: String.trim_trailing(p, "/")

      names =
        for %{"name" => "inflect", "receiver" => %{"name" => "inflector", "receiver" => r}} = c <- said, loader?.(r), %{"type" => "assoc_node", "key" => %{"unescaped" => k}, "value" => %{"unescaped" => v}} <- nodes(c["arguments"]),
            into: %{}, do: {k, v}

      name = fn part, rel -> names[part] || if(part == "version" and rel == gem <> "/version", do: "VERSION", else: camelize(part, %{})) end

      rels =
        for {dir, rel} <- dir_files([{dir, []}], &RuBEAM.Cache.glob/1), rel != gem, path = Path.join(dir, rel),
            not Enum.any?(ignored, &(path == Path.rootname(&1) or String.starts_with?(path, &1 <> "/"))),
            do: rel

      folders =
        for rel <- rels, folder <- rel |> String.split("/") |> Enum.drop(-1) |> Enum.scan(&(&2 <> "/" <> &1)), folder != gem, folder not in rels, uniq: true,
            do: folder |> String.split("/") |> Enum.map_join("::", &name.(&1, folder))

      if folders != [], do: Process.put(:rubeam_gem_modules, [{file, folders} | Process.get(:rubeam_gem_modules, [])])
      for rel <- rels, do: path_const(dir, rel, &name.(&1, rel))
    else
      _ -> []
    end
  end

  defp gem_files(_, _), do: []

  # {the variable or constant it's kept in, the call}
  defp for_gem(%{"type" => t, "name" => name, "value" => %{"type" => "call_node", "name" => "for_gem", "receiver" => %{} = r} = c})
       when t in ["local_variable_write_node", "constant_write_node", "instance_variable_write_node"],
       do: if(RuBEAM.Compiler.Namespaces.path_name(r) in ["Zeitwerk::Loader", "::Zeitwerk::Loader"], do: {name, c})

  defp for_gem(_), do: nil

  # those that run where they are
  defp run_nodes(%{"type" => "def_node"}), do: []
  defp run_nodes(%{"type" => _} = n), do: [n | n |> Map.values() |> Enum.flat_map(&run_nodes/1)]
  defp run_nodes(l) when is_list(l), do: Enum.flat_map(l, &run_nodes/1)
  defp run_nodes(%{} = m), do: m |> Map.values() |> Enum.flat_map(&run_nodes/1)
  defp run_nodes(_), do: []

  # `helper Turbo::Engine.helpers` in an engine's class: Rails makes a module of all
  # those in the engine's app/helpers, found by their files' names. Named here.
  defp engine_helpers(%{"type" => "class_node", "superclass" => %{}} = n) do
    case app_dirs(n) do
      {:engine, dirs, _} ->
        rels = for {_, rel} <- dir_files(Enum.filter(dirs, &(Path.basename(elem(&1, 0)) == "helpers"))), String.ends_with?(rel, "_helper"), do: rel
        name = n["constant_path"] |> RuBEAM.Compiler.Namespaces.path_name() |> String.split("::") |> List.last()
        n |> hooks_in_loops() |> named_helpers(name, rels)

      _ ->
        n
    end
  end

  defp engine_helpers(%{"type" => t, "body" => %{"body" => stmts} = b} = n) when t in ["module_node", "class_node"] and is_list(stmts),
    do: %{n | "body" => %{b | "body" => Enum.map(stmts, &engine_helpers/1)}}

  defp engine_helpers(n), do: n

  defp hooks_in_loops(%{"type" => "statements_node", "body" => stmts} = b), do: %{b | "body" => stmts |> Enum.flat_map(&RuBEAM.Lower.each_hook/1) |> Enum.map(&hooks_in_loops/1)}
  defp hooks_in_loops(%{} = n), do: Map.new(n, fn {k, v} -> {k, hooks_in_loops(v)} end)
  defp hooks_in_loops(n), do: n

  defp named_helpers(%{"type" => "call_node", "receiver" => nil, "name" => "helper", "arguments" => %{"arguments" => args} = as} = c, engine, rels) do
    args =
      Enum.flat_map(args, fn
        %{"type" => "call_node", "name" => "helpers", "arguments" => nil, "receiver" => r} = a ->
          if List.last(String.split(RuBEAM.Compiler.Namespaces.path_name(r) || "", "::")) == engine, do: Enum.map(rels, &helper_const(&1, a["line"])), else: [a]

        a ->
          [a]
      end)

    %{c | "arguments" => %{as | "arguments" => args}}
  end

  defp named_helpers(%{} = n, engine, rels), do: Map.new(n, fn {k, v} -> {k, named_helpers(v, engine, rels)} end)
  defp named_helpers(l, engine, rels) when is_list(l), do: Enum.map(l, &named_helpers(&1, engine, rels))
  defp named_helpers(x, _, _), do: x

  defp helper_const(rel, l) do
    [first | rest] = rel |> String.split("/") |> Enum.map(&camelize(&1, %{}))

    Enum.reduce(rest, %{"type" => "constant_read_node", "name" => first, "line" => l}, fn name, outer ->
      %{"type" => "constant_path_node", "parent" => outer, "name" => name, "line" => l}
    end)
  end

  # {:engine | :application | nil, [{dir, folders in it that aren't autoloaded}], acronyms}
  defp app_dirs(n) do
    with name when name in ["Rails::Engine", "::Rails::Engine", "Rails::Application", "::Rails::Application"] <- RuBEAM.Compiler.Namespaces.path_name(n["superclass"]),
         kind = if(String.ends_with?(name, "Application"), do: :application, else: :engine),
         {file, _} when is_binary(file) <- decode_line(n["line"]),
         [_, _ | _] = parts <- String.split(file, if(kind == :engine, do: "/lib/", else: "/config/")) do
      root = parts |> Enum.drop(-1) |> Enum.join(if(kind == :engine, do: "/lib/", else: "/config/"))

      dirs =
        for dir <- Path.wildcard(root <> "/app/*") ++ Path.wildcard(root <> "/app/*/concerns"),
            Path.basename(dir) not in ["assets", "javascript", "views"],
            do: {dir, if(Path.basename(dir) == "concerns", do: [], else: ["concerns"])}

      if kind == :engine, do: {kind, dirs, %{}}, else: {kind, dirs ++ autoload_lib(n, root), acronyms(root)}
    else
      _ -> {nil, [], %{}}
    end
  end

  # `config.autoload_lib(ignore: %w[assets tasks])` in the application's class
  defp autoload_lib(n, root) do
    for %{"type" => "call_node", "name" => name, "receiver" => %{"name" => "config"}} = c when name in ["autoload_lib", "autoload_lib_once"] <- (n["body"] || %{})["body"] || [] do
      {root <> "/lib", for(%{"type" => "string_node", "unescaped" => s} <- nodes(c["arguments"]), do: s)}
    end
  end

  defp nodes(%{"type" => _} = n), do: [n | n |> Map.values() |> Enum.flat_map(&nodes/1)]
  defp nodes(l) when is_list(l), do: Enum.flat_map(l, &nodes/1)
  defp nodes(%{} = m), do: m |> Map.values() |> Enum.flat_map(&nodes/1)
  defp nodes(_), do: []

  # `inflect.acronym "HTTP"` in config/initializers/inflections.rb: restricted_http is RestrictedHTTP
  defp acronyms(root) do
    case File.read(root <> "/config/initializers/inflections.rb") do
      {:ok, src} ->
        for %{"type" => "call_node", "name" => "acronym", "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => a}]}} <- src |> Parser.parse_string!("inflections.rb") |> body() |> nodes(),
            into: %{}, do: {String.downcase(a), a}

      _ ->
        %{}
    end
  end

  defp camelize(s, acronyms), do: s |> String.split("_") |> Enum.map_join(&(acronyms[&1] || Macro.camelize(&1)))

  defp dir_files(dirs, wildcard \\ &Path.wildcard/1) do
    for {dir, skip} <- dirs, f <- wildcard.(dir <> "/**/*.rb"), rel = f |> Path.relative_to(dir) |> Path.rootname(), hd(String.split(rel, "/")) not in skip, do: {dir, rel}
  end

  # The application's own files, all of them (Rails finds a class by its name at
  # run time: `class_name: "User"`, `"rooms#show"`), where Rails has them loaded
  # in production: in `Rails.application.initialize!`, after the initializers and
  # before the `to_prepare` and `after_initialize` blocks, which use them.
  # What needs one of them sooner moves it up (see move).
  defp application_files(stmts, file, load_path, seen) do
    app = Enum.find_value(stmts, &application_class/1)
    at = app && Enum.find_index(stmts, &match?(%{"type" => "call_node", "name" => "initialize!", "receiver" => %{"name" => "application", "receiver" => %{"name" => "Rails"}}}, &1))

    if at do
      {_, dirs, acronyms} = app_dirs(app)
      {app_file, _} = decode_line(app["line"])
      root = app_file |> Path.dirname() |> Path.dirname()
      RuBEAM.Cache.glob(root <> "/app/*")
      files = dir_files(dirs, &RuBEAM.Cache.glob/1)
      rels = MapSet.new(files, &elem(&1, 1))
      l = Enum.at(stmts, at)["line"]

      # (a folder with no file of its own is a module: app/models/rooms/*.rb and no rooms.rb)
      modules =
        for {_, rel} <- files, parts = String.split(rel, "/"), k <- 1..(length(parts) - 1)//1, parent = Enum.take(parts, k),
            not MapSet.member?(rels, Enum.join(parent, "/")), uniq: true, do: Enum.map(parent, &camelize(&1, acronyms))

      modules =
        for path <- modules do
          # (`module Admin::Reports`: Admin may be a class, app/models/admin.rb's)
          at =
            Enum.reduce(path, nil, fn
              name, nil -> %{"type" => "constant_read_node", "name" => name, "line" => l}
              name, outer -> %{"type" => "constant_path_node", "parent" => outer, "name" => name, "line" => l}
            end)

          %{"type" => "module_node", "line" => l, "name" => List.last(path), "constant_path" => at, "body" => %{"type" => "statements_node", "line" => l, "body" => []}}
        end

      # (Rails puts the application's lib on $LOAD_PATH)
      lib = Path.join(root, "lib")
      Process.put(:rubeam_app_root, root <> "/")
      {before, [init | rest]} = Enum.split(stmts, at)
      shims = for {railtie, shim} <- [{"action_controller", "app_routes"}, {"action_mailer", "mailer_routes"}],
                  Enum.any?(seen, &String.ends_with?(&1, "/#{railtie}/railtie.rb")), do: %{require_node("rubeam/" <> shim) | "name" => "require"}
      shims = shims ++ if(Enum.any?(seen, &String.ends_with?(&1, "/action_cable/engine.rb")), do: cable_adapter(root), else: [])
      {routes, seen} = expand_stmts(shims, file, load_path ++ [lib], seen)

      {startup, reopened, seen} = startup_files(engine_roots(before) ++ [root], root, load_path ++ [lib], seen)
      {loaded, seen} = files |> Enum.map(fn {dir, rel} -> require_node(Path.join(dir, rel <> ".rb")) end) |> expand_stmts(file, load_path ++ [lib], seen)
      # (initialize! up to where Rails loads the application, the application, the
      # rest of initialize!: shims/patches/rails/initializable.after.rb)
      {before ++ startup ++ [%{init | "name" => "initialize_to_app!"} | routes ++ modules] ++ loaded ++ reopened ++ [init | rest], seen}
    else
      {stmts, seen}
    end
  end

  # The files Rails loads by their paths as it boots: the environment's, the
  # initializers, the routes and the locales written in Ruby, of the engines and the application. Each is a
  # block kept under its path (RuBEAM.Native.Startup), which Rails' `load` or
  # `require` of that path calls: they run when and in the order Rails has them.
  # What can't be in a block goes before it: the files it requires, its classes,
  # modules and methods, and a library class's `X.prepend M`.
  # -> {statements, reopenings for after the application's files, seen}
  defp startup_files(roots, app_root, load_path, seen) do
    env = RuBEAM.Gemfile.env()

    paths =
      for root <- roots,
          pattern <- if(root == app_root, do: ["config/environments/#{env}.rb"], else: []) ++ ["config/initializers/**/*.rb", "config/routes.rb", "config/locales/**/*.rb"],
          path <- root |> Path.join(pattern) |> RuBEAM.Cache.glob() |> Enum.sort(),
          do: path

    # (rails-i18n has its locales' plural rules in Ruby, in a folder of its own)
    rules =
      for file <- seen, is_binary(file), String.ends_with?(file, "/lib/rails_i18n/railtie.rb"),
          path <- file |> String.replace_suffix("/lib/rails_i18n/railtie.rb", "/rails/*/*.rb") |> RuBEAM.Cache.glob() |> Enum.sort(),
          do: path

    paths = rules ++ paths

    Enum.reduce(paths, {[], [], seen}, fn path, {done, reopened, seen} ->
      {replacement, appended} = RuBEAM.Native.patch(path)
      stmts = (replacement || RuBEAM.Cache.read_source!(path)) <> "\n" <> (appended || "") |> parse(path, offset: line_offset(path), signatures: false) |> body()

      {own, {front, later}} =
        Enum.flat_map_reduce(stmts, {[], []}, fn st, {front, later} ->
          st = static_paths(st, app_root)

          cond do
            reqs = static_requires(st, app_root) -> {[], {front ++ reqs, later}}
            reopening = autoloader_hook(st) -> {[], {front, later ++ [reopening]}}
            definition?(st) -> {[], {front ++ [st], later}}
            true -> {[st], {front, later}}
          end
        end)

      l = line_offset(path) + 1
      block = put_in(startup_block(path, l), ["arguments", "arguments", Access.at(3), "body"], %{"type" => "statements_node", "line" => l, "body" => own})
      {stmts, seen} = expand_stmts(front ++ [block], path, load_path, MapSet.put(seen, path))
      {done ++ [file_mark(:from, path) | stmts] ++ [file_mark(:to, path)], reopened ++ later, seen}
    end)
  end

  defp startup_block(path, l) do
    lit = &%{"type" => &1, "unescaped" => &2, "line" => l}

    %{"type" => "call_node", "receiver" => nil, "name" => "__native__", "block" => nil, "line" => l,
      "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [
        lit.("symbol_node", "Startup"), lit.("symbol_node", "define"), lit.("string_node", path),
        %{"type" => "lambda_node", "line" => l, "parameters" => nil, "body" => nil}]}}
  end

  # the folders of the program's engines (gems') that have a config/
  defp engine_roots(stmts), do: stmts |> Enum.flat_map(&engine_roots_in/1) |> Enum.uniq()

  defp engine_roots_in(%{"type" => "class_node", "superclass" => %{}} = n) do
    with name when name in ["Rails::Engine", "::Rails::Engine"] <- RuBEAM.Compiler.Namespaces.path_name(n["superclass"]),
         {file, _} when is_binary(file) <- decode_line(n["line"]),
         [_, _ | _] = parts <- String.split(file, "/lib/"),
         root = parts |> Enum.drop(-1) |> Enum.join("/lib/"),
         true <- File.dir?(root <> "/config"),
         do: [root], else: (_ -> [])
  end

  defp engine_roots_in(%{"type" => t, "body" => %{"body" => stmts}}) when t in ["module_node", "class_node"] and is_list(stmts), do: Enum.flat_map(stmts, &engine_roots_in/1)
  defp engine_roots_in(_), do: []

  defp definition?(%{"type" => t}) when t in ["class_node", "module_node", "def_node"], do: true
  defp definition?(%{"type" => "call_node", "name" => n, "receiver" => %{"type" => t}, "block" => nil, "arguments" => %{"arguments" => args}})
       when n in ["include", "extend", "prepend"] and t in ["constant_read_node", "constant_path_node"],
       do: Enum.all?(args, &(&1["type"] in ["constant_read_node", "constant_path_node"]))
  # (`I18n::Config.class_eval { def locale = … }`: RuBEAM.Lower makes a class body of it)
  defp definition?(%{"type" => "call_node", "name" => n, "receiver" => %{"type" => t}, "arguments" => nil,
                     "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => [_ | _] = body}}})
       when n in ["class_eval", "module_eval"] and t in ["constant_read_node", "constant_path_node"],
       do: Enum.all?(body, &(&1["type"] == "def_node"))
  defp definition?(_), do: false

  # `Rails.autoloaders.main.on_load("ActiveStorage::DiskController") { |controller| controller.include X }`
  # is run when Rails has loaded that class: a reopening of it
  defp autoloader_hook(%{"type" => "call_node", "name" => "on_load", "receiver" => %{"name" => "main", "receiver" => %{"name" => "autoloaders"}},
                         "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => name}]}, "block" => %{"type" => "block_node"} = b} = n) do
    param = get_in(b, ["parameters", "parameters", "requireds", Access.at(0), "name"])
    l = n["line"]

    %{"type" => "class_node", "line" => l, "name" => name |> String.split("::") |> List.last(), "superclass" => nil,
      "constant_path" => name |> String.split("::") |> Enum.reduce(nil, fn
        c, nil -> %{"type" => "constant_read_node", "name" => c, "line" => l}
        c, parent -> %{"type" => "constant_path_node", "name" => c, "parent" => parent, "line" => l}
      end),
      "body" => self_for(b["body"], param)}
  end

  defp autoloader_hook(_), do: nil

  # (a call on it has no receiver, as declarations are written; `x.y = z` needs one)
  defp self_for(%{"type" => "call_node", "receiver" => %{"type" => "local_variable_read_node", "name" => v}, "name" => name} = n, v) do
    recv = if String.ends_with?(name, "="), do: %{"type" => "self_node", "line" => n["line"]}
    n |> Map.delete("receiver") |> self_for(v) |> Map.put("receiver", recv)
  end

  defp self_for(%{"type" => "local_variable_read_node", "name" => v} = n, v), do: %{"type" => "self_node", "line" => n["line"]}
  defp self_for(%{} = n, v), do: Map.new(n, fn {k, x} -> {k, self_for(x, v)} end)
  defp self_for(l, v) when is_list(l), do: Enum.map(l, &self_for(&1, v))
  defp self_for(x, _), do: x

  # `require Rails.root.join("lib/x")`: a require of that path
  defp static_paths(%{"type" => "call_node", "receiver" => nil, "name" => "require", "block" => nil, "arguments" => %{"arguments" => [%{"type" => t} = arg]} = args} = n, root)
       when t != "string_node" do
    case static_string(arg, %{}, root) do
      nil -> n
      s -> %{n | "arguments" => %{args | "arguments" => [%{"type" => "string_node", "unescaped" => s, "line" => n["line"]}]}}
    end
  end

  defp static_paths(%{} = n, root), do: Map.new(n, fn {k, v} -> {k, static_paths(v, root)} end)
  defp static_paths(l, root) when is_list(l), do: Enum.map(l, &static_paths(&1, root))
  defp static_paths(x, _), do: x

  # `%w[ rails_ext ].each { |dir| Dir["#{Rails.root}/lib/#{dir}/*"].each { |path| require "#{dir}/#{File.basename(path)}" } }`:
  # the requires it comes to, or nil
  defp static_requires(st, root), do: static_requires(st, %{}, root)

  defp static_requires(%{"type" => "call_node", "name" => "each", "receiver" => list,
                         "block" => %{"type" => "block_node", "parameters" => %{"parameters" => %{"requireds" => [%{"name" => v}]}}, "body" => %{"body" => body}}}, vars, root) do
    with items when is_list(items) <- static_list(list, vars, root) do
      all = for item <- items, st <- body, do: static_requires(st, Map.put(vars, v, item), root)
      if all != [] and Enum.all?(all), do: Enum.concat(all)
    end
  end

  defp static_requires(%{"type" => "call_node", "receiver" => nil, "name" => n, "block" => nil, "arguments" => %{"arguments" => [arg]}} = c, vars, root)
       when n in ["require", "load"] and vars != %{} do
    if s = static_string(arg, vars, root),
      do: [%{c | "name" => "require", "arguments" => %{c["arguments"] | "arguments" => [%{"type" => "string_node", "unescaped" => s, "line" => c["line"]}]}}]
  end

  defp static_requires(_, _, _), do: nil

  defp static_list(%{"type" => "array_node", "elements" => es}, vars, root) do
    ss = Enum.map(es, &static_string(&1, vars, root))
    if Enum.all?(ss), do: ss
  end

  defp static_list(%{"type" => "call_node", "name" => "sort", "arguments" => nil, "block" => nil, "receiver" => r}, vars, root), do: static_list(r, vars, root)

  defp static_list(%{"type" => "call_node", "name" => g, "receiver" => %{"type" => "constant_read_node", "name" => "Dir"}, "arguments" => %{"arguments" => [pat]}}, vars, root)
       when g in ["glob", "[]"] do
    if p = static_string(pat, vars, root), do: p |> RuBEAM.Cache.glob() |> Enum.sort()
  end

  defp static_list(_, _, _), do: nil

  defp static_string(%{"type" => "string_node", "unescaped" => s}, _, _), do: s
  defp static_string(%{"type" => "local_variable_read_node", "name" => v}, vars, _), do: vars[v]
  defp static_string(%{"type" => "call_node", "name" => "__dir__", "receiver" => nil}, vars, _), do: vars["__dir__"]
  defp static_string(%{"type" => "embedded_statements_node", "statements" => %{"body" => [n]}}, vars, root), do: static_string(n, vars, root)

  defp static_string(%{"type" => "interpolated_string_node", "parts" => parts}, vars, root) do
    ss = Enum.map(parts, &static_string(&1, vars, root))
    if Enum.all?(ss), do: Enum.join(ss)
  end

  defp static_string(%{"type" => "call_node", "name" => "root", "arguments" => nil, "receiver" => %{"type" => "constant_read_node", "name" => "Rails"}}, _, root), do: root

  defp static_string(%{"type" => "call_node", "name" => "to_s", "arguments" => nil, "receiver" => %{} = r}, vars, root), do: static_string(r, vars, root)

  # (File's own that only work on the text of a path)
  defp static_string(%{"type" => "call_node", "name" => n, "receiver" => %{"type" => "constant_read_node", "name" => "File"}, "block" => nil,
                       "arguments" => %{"arguments" => args}}, vars, root) when n in ["join", "dirname", "expand_path"] do
    ss = Enum.map(args, &static_string(&1, vars, root))

    case Enum.all?(ss) && {n, ss} do
      {"join", _} -> RuBEAM.Native.Files.call("File", "join", ss)
      {"dirname", [_]} -> RuBEAM.Native.Files.call("File", "dirname", ss)
      {"expand_path", [p]} -> Path.expand(p)
      {"expand_path", [p, dir]} -> Path.expand(p, Path.expand(dir))
      _ -> nil
    end
  end

  defp static_string(%{"type" => "call_node", "name" => "+", "receiver" => %{} = a, "arguments" => %{"arguments" => [b]}}, vars, root) do
    with a when a != nil <- static_string(a, vars, root), b when b != nil <- static_string(b, vars, root), do: a <> b
  end

  defp static_string(%{"type" => "call_node", "name" => n, "receiver" => %{} = r, "arguments" => %{"arguments" => args}}, vars, root) when n in ["join", "basename"] do
    ss = Enum.map(args, &static_string(&1, vars, root))

    cond do
      not Enum.all?(ss) -> nil
      n == "basename" and match?(%{"type" => "constant_read_node", "name" => "File"}, r) and length(ss) == 1 -> Path.basename(hd(ss))
      n == "join" and match?(%{"type" => "constant_read_node", "name" => "File"}, r) -> Path.join(ss)
      n == "join" and match?(%{"name" => "root"}, r) -> (dir = static_string(r, vars, root)) && Path.join([dir | ss])
      true -> nil
    end
  end

  defp static_string(_, _, _), do: nil

  defp application_class(%{"type" => "class_node", "superclass" => %{}} = n), do: if(elem(app_dirs(n), 0) == :application, do: n)
  defp application_class(%{"type" => "module_node", "body" => %{"body" => stmts}}) when is_list(stmts), do: Enum.find_value(stmts, &application_class/1)
  defp application_class(_), do: nil

  # ctx: {module path (for ActiveSupport::Autoload's default paths), under, at}
  defp strip_autoloads(n, acc), do: strip_autoloads(n, acc, {[], nil, nil})

  defp strip_autoloads(%{"type" => "statements_node", "body" => b} = n, acc, ctx) do
    {b, acc} =
      Enum.flat_map_reduce(b, acc, fn st, acc ->
        case autoload_decl(st, ctx) do
          {:block, inner} -> (fn {_, acc} -> {[], acc} end).(strip_autoloads(st["block"]["body"] || %{"type" => "statements_node", "body" => []}, acc, inner))
          {c, p} ->
            owners = Process.get({:rubeam_autoload_in, c, p}, [])
            Process.put({:rubeam_autoload_in, c, p}, Enum.uniq([ctx |> elem(0) |> Enum.join("::") | owners]))
            {[], [{c, p} | acc]}
          nil -> (fn {st, acc} -> {[st], acc} end).(strip_autoloads(st, acc, ctx))
        end
      end)

    {%{n | "body" => b}, acc}
  end

  defp strip_autoloads(%{"type" => t} = n, acc, {mods, _, _}) when t in ["module_node", "class_node", "singleton_class_node"] do
    mods =
      case t do
        "singleton_class_node" -> mods
        _ -> mods ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"]]
      end

    case n["body"] do
      nil -> {n, acc}
      b -> (fn {b, acc} -> {%{n | "body" => b}, acc} end).(strip_autoloads(b, acc, {mods, nil, nil}))
    end
  end

  # `if Rails.env.test? … autoload :TestHelpers … end`: declared whatever the condition says when it runs (only what the
  # program names is loaded)
  defp strip_autoloads(%{"type" => t} = n, acc, ctx) when t in ["if_node", "unless_node", "else_node"] do
    Enum.reduce(["statements", "subsequent", "else_clause"], {n, acc}, fn k, {n, acc} ->
      case n do
        %{^k => %{"type" => _} = b} -> (fn {b, acc} -> {%{n | k => b}, acc} end).(strip_autoloads(b, acc, ctx))
        _ -> {n, acc}
      end
    end)
  end

  defp strip_autoloads(n, acc, _ctx), do: {n, acc}

  defp autoload_decl(%{"type" => "call_node", "name" => "autoload", "receiver" => r, "block" => nil,
                       "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => c}, %{"type" => "string_node", "unescaped" => p}]}}, _ctx)
       when r == nil or :erlang.map_get("type", r) == "self_node",
       do: {c, p}

  # ActiveSupport::Autoload: `autoload :Concern` in `module ActiveSupport` is
  # active_support/concern (under `autoload_under "x"`: active_support/x/…;
  # in `autoload_at "path"`: that path)
  defp autoload_decl(%{"type" => "call_node", "name" => "autoload", "receiver" => nil, "block" => nil,
                       "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => c}]}}, {mods, under, at})
       when mods != [] do
    path = at || underscore(Enum.join(mods ++ List.wrap(under) ++ [c], "::"))
    {c, path}
  end

  defp autoload_decl(%{"type" => "call_node", "name" => n, "receiver" => nil, "block" => %{"type" => "block_node"}} = c, {mods, under, at})
       when n in ["eager_autoload", "autoload_under", "autoload_at"] do
    arg =
      case c["arguments"] do
        %{"arguments" => [%{"type" => "string_node", "unescaped" => s}]} -> s
        _ -> nil
      end

    case n do
      "eager_autoload" -> {:block, {mods, under, at}}
      "autoload_under" -> {:block, {mods, arg, at}}
      "autoload_at" -> {:block, {mods, under, arg}}
    end
  end

  defp autoload_decl(_, _), do: nil

  # ActiveSupport::Inflector.underscore without acronyms
  defp underscore(s) do
    s
    |> String.replace("::", "/")
    |> then(&Regex.replace(~r/([A-Z\d]+)([A-Z][a-z])/, &1, "\\1_\\2"))
    |> then(&Regex.replace(~r/([a-z\d])([A-Z])/, &1, "\\1_\\2"))
    |> String.replace("-", "_")
    |> String.downcase()
  end

  defp cached_resolve(name, file, load_path) do
    key = {__MODULE__, :resolve, name, file, load_path}

    case Process.get(key, :none) do
      :none -> tap(resolve("require", name, file, load_path), &Process.put(key, &1))
      v -> v
    end
  end

  # {constant name => where it's mentioned: {what's written before it ("A::B" of
  #  A::B::C, nil, or :any when computed), the module around it},
  #  module's last name => the last names of what it extends and includes}
  defp mentioned_consts(stmts, acc), do: mentions(stmts, "", acc)

  # Action Cable requires the adapter config/cable.yml names as it's first used
  defp cable_adapter(root) do
    path = Path.join(root, "config/cable.yml")

    with {:ok, yml} <- RuBEAM.Cache.read_source(path),
         Process.put(:rubeam_extra_sources, [path | Process.get(:rubeam_extra_sources) || []]),
         sections = Regex.scan(~r/^(\w+):[ \t]*(?:&(\w+))?.*\n((?:[ \t]+.*\n?|[ \t]*#.*\n|\s*\n)*)/m, yml, capture: :all_but_first),
         name when name not in [nil, "async", "inline", "test"] <- yml_adapter(sections, RuBEAM.Gemfile.env()) do
      [%{require_node("action_cable/subscription_adapter/" <> name) | "name" => "require"}]
    else
      _ -> []
    end
  end

  # (the environment's own, or that of the `<<: *default` it's made from)
  defp yml_adapter(sections, name) do
    case Enum.find(sections, fn [key, anchor | _] -> name in [key, "*" <> anchor] end) do
      [_, _, body] ->
        case Regex.run(~r/^\s+adapter:\s*["']?(\w+)/m, body) || Regex.run(~r/^\s+<<:\s*(\*\w+)/m, body) do
          [_, "*" <> _ = ref] -> yml_adapter(sections, ref)
          [_, adapter] -> adapter
          nil -> nil
        end

      nil ->
        nil
    end
  end

  defp mentions(%{"type" => t, "constant_path" => cp} = n, lex, acc) when t in ["class_node", "module_node"] do
    name = RuBEAM.Compiler.Namespaces.path_name(cp) || ""
    acc = mentions(cp, lex, acc)
    acc = if n["superclass"], do: n["superclass"] |> mentions(lex, acc) |> ancestor(name, n["superclass"]), else: acc
    mentions(n["body"], if(lex == "", do: name, else: lex <> "::" <> name), acc)
  end

  # `has_many :variant_records, class_name: "ActiveStorage::VariantRecord"`
  defp mentions(%{"type" => "assoc_node", "key" => %{"type" => "symbol_node", "unescaped" => "class_name"}, "value" => %{"type" => "string_node", "unescaped" => s}}, lex, acc)
       when is_binary(s) do
    if String.match?(s, ~r/\A(::)?[A-Z]\w*(::[A-Z]\w*)*\z/) do
      s
      |> String.trim_leading("::")
      |> String.split("::")
      |> Enum.reduce(nil, fn
        c, nil -> %{"type" => "constant_read_node", "name" => c}
        c, p -> %{"type" => "constant_path_node", "name" => c, "parent" => p}
      end)
      |> mentions(lex, acc)
    else
      acc
    end
  end

  defp mentions(%{"type" => "constant_path_node", "name" => c, "parent" => p}, lex, {names, anc}) when is_map(p) do
    prefix = RuBEAM.Compiler.Namespaces.path_name(p) || :any
    mentions(p, lex, {mention(names, c, {prefix, lex}), anc})
  end

  defp mentions(%{"type" => t, "name" => c} = n, lex, {names, anc}) when t in ["constant_read_node", "constant_path_node"],
    do: n |> Map.delete("name") |> Map.delete("type") |> mentions(lex, {mention(names, c, {nil, lex}), anc})

  # `ActiveSupport.on_load(:action_controller_test_case) { ActionController::TestCase… }`
  # (action_controller/railtie): the block runs when test support loads, and
  # only tests load that, requiring it themselves. Its mentions would pull in
  # ActionController::TestCase, rails-dom-testing and minitest for every app.
  defp mentions(%{"type" => "call_node", "name" => "on_load", "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => hook} | _]}} = n, lex, acc)
       when is_binary(hook) do
    if String.ends_with?(hook, ["_test_case", "_integration_test"]),
      do: acc,
      else: n |> Map.delete("type") |> mentions(lex, acc)
  end

  # `get "/blobs/:id" => "active_storage/blobs/redirect#show"` (an engine's
  # routes) names ActiveStorage::Blobs::RedirectController, and within
  # `scope module: "action_mailbox/ingresses" do … end` it's one of that module's
  defp mentions(%{"type" => "string_node", "unescaped" => s}, _lex, acc) when is_binary(s), do: route_mention(s, "", acc)

  defp mentions(%{"type" => "call_node", "receiver" => nil, "name" => "scope", "arguments" => %{"arguments" => [_ | _] = args}, "block" => %{"type" => "block_node"} = blk} = n, lex, acc) do
    module =
      Enum.find_value(args, "", fn
        %{"type" => "keyword_hash_node", "elements" => els} ->
          Enum.find_value(els, fn
            %{"key" => %{"unescaped" => "module"}, "value" => %{"unescaped" => m}} when is_binary(m) -> m <> "/"
            _ -> nil
          end)

        _ ->
          nil
      end)

    acc = if module == "", do: acc, else: blk |> strings([]) |> Enum.reduce(acc, &route_mention(&1, module, &2))
    n |> Map.delete("type") |> mentions(lex, acc)
  end

  defp mentions(%{"type" => "call_node", "name" => i, "arguments" => %{"arguments" => args}} = n, lex, acc) when i in ["include", "extend", "prepend"] do
    acc = Enum.reduce(args, acc, &ancestor(&2, lex, &1))
    n |> Map.delete("name") |> Map.delete("type") |> mentions(lex, acc)
  end

  defp mentions(%{} = node, lex, acc), do: Enum.reduce(node, acc, fn {_, v}, acc -> mentions(v, lex, acc) end)
  defp mentions(list, lex, acc) when is_list(list), do: Enum.reduce(list, acc, &mentions(&1, lex, &2))
  defp mentions(_, _, acc), do: acc

  # (Rails' own are required by its patch: shims/patches/rails/application/finisher.after.rb)
  defp route_mention("rails/" <> _, "", acc), do: acc

  defp route_mention(s, module, {names, anc} = acc) do
    if :binary.match(s, "#") != :nomatch and String.match?(s, ~r{\A[a-z][a-z0-9_]*(/[a-z][a-z0-9_]*)*#[a-z_0-9]+[?!]?\z}) do
      [path, _] = String.split(module <> s, "#")
      {mods, [c]} = path |> String.split("/") |> Enum.map(&camelize(&1, %{})) |> Enum.split(-1)
      {mention(names, c <> "Controller", {if(mods != [], do: Enum.join(mods, "::")), ""}), anc}
    else
      acc
    end
  end

  defp strings(%{"type" => "string_node", "unescaped" => s}, acc) when is_binary(s), do: [s | acc]
  defp strings(%{} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> strings(v, acc) end)
  defp strings(l, acc) when is_list(l), do: Enum.reduce(l, acc, &strings/2)
  defp strings(_, acc), do: acc

  defp mention(names, c, how), do: Map.update(names, c, MapSet.new([how]), &MapSet.put(&1, how))

  defp ancestor({names, anc} = acc, name, node) do
    case is_map(node) and RuBEAM.Compiler.Namespaces.path_name(node) do
      a when is_binary(a) -> {names, Map.update(anc, last_name(name), MapSet.new([last_name(a)]), &MapSet.put(&1, last_name(a)))}
      _ -> acc
    end
  end

  defp last_name(path), do: path |> String.split("::") |> List.last()

  # can a mention of `const` mean the one autoloaded from `path`: declared in a
  # module that's around the mention (or one of those extends or includes), or
  # that is what's written before it
  defp mentioned?({names, anc}, const, path) do
    case names do
      %{^const => ms} ->
        owners = Process.get({:rubeam_autoload_in, const, path}, [""])
        Enum.any?(ms, fn {prefix, lex} -> prefix == :any or Enum.any?(owners, &means?(&1, prefix, lex, anc)) end)

      _ ->
        false
    end
  end

  defp means?("", nil, _, _), do: true
  defp means?(owner, nil, lex, anc),
    do: lex == owner or String.starts_with?(lex, owner <> "::") or (lex != "" and inherits?(String.split(lex, "::"), last_name(owner), anc))

  defp means?(owner, prefix, _, anc) do
    prefix = String.trim_leading(prefix, "::")
    owner == prefix or String.ends_with?(owner, "::" <> prefix) or inherits?([last_name(prefix)], last_name(owner), anc)
  end

  defp inherits?(names, target, anc), do: Enum.any?(names, &is_map_key(ancestors(&1, anc), target))

  # name -> all it inherits from and includes. Asked of the same few names for every constant
  # not loaded yet, after every file: kept until a file adds to `anc`
  defp ancestors(name, anc) do
    kept =
      case Process.get(:rubeam_ancestors) do
        {of, kept} -> if :erts_debug.same(of, anc), do: kept, else: %{}
        nil -> %{}
      end

    with nil <- kept[name] do
      all = ancestors([name], anc, %{}, %{})
      Process.put(:rubeam_ancestors, {anc, Map.put(kept, name, all)})
      all
    end
  end

  defp ancestors([], _, _, all), do: all
  defp ancestors([n | rest], anc, seen, all) when is_map_key(seen, n), do: ancestors(rest, anc, seen, all)

  defp ancestors([n | rest], anc, seen, all) do
    ups = MapSet.to_list(Map.get(anc, n, MapSet.new()))
    ancestors(ups ++ rest, anc, Map.put(seen, n, true), Enum.reduce(ups, all, &Map.put(&2, &1, true)))
  end

  # `include Rails.application.routes.url_helpers` (or mounted_helpers: `main_app`): a module Rails makes as the program runs, and one with a name here
  # (shims/patches/action_dispatch/routing/route_set.after.rb)
  defp application_helpers(%{"type" => "call_node", "receiver" => nil, "name" => "include", "line" => l,
                             "arguments" => %{"arguments" => [%{"name" => helpers, "arguments" => nil, "receiver" => %{"name" => "routes",
                               "receiver" => %{"name" => "application", "receiver" => %{"type" => t, "name" => "Rails"}}}}]} = args} = n)
       when t in ["constant_read_node", "constant_path_node"] and helpers in ["url_helpers", "mounted_helpers"] do
    mod = if helpers == "url_helpers", do: "ApplicationUrlHelpers", else: "MountedHelpers"
    name = Enum.reduce(["ActionDispatch", "Routing", "RouteSet", mod], nil, &%{"type" => "constant_path_node", "parent" => &2, "name" => &1, "line" => l})
    %{n | "arguments" => %{args | "arguments" => [name]}}
  end

  # (`… if defined?(Rails.application.routes)`, as ViewComponent's base class has it: there when the program runs)
  defp application_helpers(%{"type" => "if_node", "subsequent" => nil, "statements" => %{"body" => [%{"name" => "include"} = inc]}, "predicate" =>
                               %{"type" => "defined_node", "value" => %{"type" => "call_node", "name" => "routes", "receiver" =>
                                 %{"name" => "application", "receiver" => %{"name" => "Rails"}}}}} = n) do
    case application_helpers(inc) do
      ^inc -> n
      found -> found
    end
  end

  defp application_helpers(%{} = n), do: Map.new(n, fn {k, v} -> {k, application_helpers(v)} end)
  defp application_helpers(l) when is_list(l), do: Enum.map(l, &application_helpers/1)
  defp application_helpers(x), do: x

  defp parse(src, path, opts) do
    ast = Parser.parse!(src, path, opts)
    ast = if src =~ "register_autoload ", do: autoloads(ast), else: ast
    ast = if src =~ ~r/^\s*devise :/m, do: RuBEAM.Devise.written_out(ast), else: ast
    ast = if src =~ ~r/^\s*(extend|include) (::)?FriendlyId\b|^\s*friendly_id[ (]/m, do: RuBEAM.FriendlyId.written_out(ast), else: ast
    ast = if src =~ ~r/routes\.(url|mounted)_helpers/, do: application_helpers(ast), else: ast
    if src =~ "@@", do: note_settings(ast["statements"], [])
    ast = if src =~ ".constantize", do: set_superclasses(ast), else: ast
    ast = hook_constants(ast, src)
    ast = if src =~ "$VERBOSE", do: Map.new(ast, fn {k, v} -> {k, without_verbose(v)} end), else: ast
    if src =~ "cache_store" or src =~ "lookup_store", do: cache_stores(ast), else: ast
  rescue
    e -> if System.get_env("RUBEAM_DEBUG_MISSING"), do: (IO.puts(:stderr, "[unparsed] #{path}: #{Exception.message(e)}"); nil), else: reraise(e, __STACKTRACE__)
  end

  # `class DeviseController < Devise.parent_controller.constantize`: classes are made when
  # compiling, so the superclass is the one the module gives the setting itself
  # (`@@parent_controller = "ApplicationController"`). Another one, set by the program, is an
  # error when the class is reached.
  defp note_settings(%{"type" => t, "body" => b} = n, lex) when t in ["module_node", "class_node"],
    do: note_settings(b, [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) | lex])

  defp note_settings(%{"type" => "statements_node", "body" => b}, lex), do: Enum.each(b, &note_settings(&1, lex))

  defp note_settings(%{"type" => "class_variable_write_node", "name" => "@@" <> name, "value" => %{"type" => "string_node", "unescaped" => s}}, [_ | _] = lex) do
    if s =~ ~r/\A(::)?[A-Z]\w*(::[A-Z]\w*)*\z/, do: Process.put({:rubeam_setting, lex |> Enum.reverse() |> Enum.join("::"), name}, s)
  end

  defp note_settings(_, _), do: nil

  defp set_superclasses(ast), do: Map.new(ast, fn {k, v} -> {k, set_superclass(v)} end)

  defp set_superclass(%{"type" => "class_node", "superclass" => %{"type" => "call_node", "name" => "constantize", "receiver" =>
                          %{"type" => "call_node", "name" => name, "arguments" => nil, "receiver" => %{"type" => t} = mod}} = sup} = n)
       when t in ["constant_read_node", "constant_path_node"] do
    owner = String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(mod) || "", "::")

    case Process.get({:rubeam_setting, owner, name}) do
      nil ->
        n

      s ->
        l = sup["line"]
        lit = String.trim_leading(s, "::")
        path = lit |> String.split("::") |> Enum.reduce(nil, &%{"type" => "constant_path_node", "parent" => &2, "name" => &1, "line" => l})

        # (nil: this file runs before the module's own has given the setting its value)
        %{"statements" => %{"body" => [check]}} =
          Parser.parse_string!("raise NotImplementedError, \"#{owner}.#{name} = \#{#{owner}.#{name}.inspect}: the superclass is fixed when " <>
                                 "RuBEAM compiles, so it must be #{lit}\" unless [\"\", #{inspect(lit)}].include?(#{owner}.#{name}.to_s.delete_prefix(\"::\"))", "superclass")

        body = n["body"] || %{"type" => "statements_node", "line" => l, "body" => []}
        %{n | "superclass" => path, "body" => %{body | "body" => [at_line(check, l) | body["body"]]}}
    end
  end

  defp set_superclass(%{} = n), do: Map.new(n, fn {k, v} -> {k, set_superclass(v)} end)
  defp set_superclass(l) when is_list(l), do: Enum.map(l, &set_superclass/1)
  defp set_superclass(v), do: v

  # `def self.extended(mod) = mod.const_set(:ServiceError, Class.new(ServiceError))` (aws-sdk's
  # DynamicErrors): the modules that `extend` it have classes under theirs, so theirs is made
  # when compiling, where they extend it, and the hook leaves it as it is. (src: nil for the program's own file)
  defp hook_constants(ast, src) do
    if src == nil or (src =~ "const_set" and src =~ ~r/def self\.(extended|included)/),
      do: %{ast | "statements" => note_hooks(ast["statements"], [], class_paths(ast["statements"], []))},
      else: ast
  end

  defp class_paths(%{"type" => t, "body" => b} = n, lex) when t in ["module_node", "class_node"] do
    path = lex ++ [String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "", "::")]
    if(t == "class_node", do: [Enum.join(path, "::")], else: []) ++ class_paths(b, path)
  end

  defp class_paths(%{"type" => "statements_node", "body" => b}, lex), do: Enum.flat_map(b, &class_paths(&1, lex))
  defp class_paths(_, _), do: []

  defp note_hooks(%{"type" => t, "body" => b} = n, lex, known) when t in ["module_node", "class_node"],
    do: %{n | "body" => note_hooks(b, lex ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"])], known)}

  defp note_hooks(%{"type" => "statements_node", "body" => b} = n, lex, known), do: %{n | "body" => Enum.map(b, &note_hooks(&1, lex, known))}

  defp note_hooks(%{"type" => "def_node", "name" => hook, "receiver" => %{"type" => "self_node"}, "parameters" => %{"requireds" => [%{"name" => mod}]},
                    "body" => %{"type" => "statements_node", "body" => stmts} = b} = d, [_ | _] = lex, known) when hook in ["extended", "included"] do
    stmts =
      Enum.map(stmts, fn
        %{"type" => "call_node", "name" => "const_set", "receiver" => %{"type" => "local_variable_read_node", "name" => ^mod},
          "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => const},
            %{"type" => "call_node", "name" => "new", "block" => nil, "receiver" => %{"type" => "constant_read_node", "name" => "Class"},
              "arguments" => %{"arguments" => [%{"type" => st} = sup]}}]}} = set when st in ["constant_read_node", "constant_path_node"] ->
          name = RuBEAM.Compiler.Namespaces.path_name(sup)

          case Enum.find(for(i <- length(lex)..0//-1, do: Enum.join(Enum.take(lex, i) ++ [name], "::")), &(&1 in known)) do
            nil ->
              set

            full ->
              key = if hook == "extended", do: "extend", else: "include"
              all = Process.get(:rubeam_hook_constants, %{})
              Process.put(:rubeam_hook_constants, Map.update(all, {key, Enum.join(lex, "::")}, [{const, full}], &Enum.uniq(&1 ++ [{const, full}])))

              %{"statements" => %{"body" => [%{"statements" => body} = check]}} = Parser.parse_string!("nil unless #{mod}.const_defined?(:#{const}, false)", "hook")
              check = put_in(check, ["predicate", "receiver"], set["receiver"])
              at_line(%{check | "statements" => %{body | "body" => [set]}}, set["line"])
          end

        st ->
          st
      end)

    %{d | "body" => %{b | "body" => stmts}}
  end

  defp note_hooks(n, _, _), do: n

  defp with_hook_constant(%{"type" => t, "body" => %{"type" => "statements_node", "body" => b} = body} = n) when t in ["module_node", "class_node"],
    do: [%{n | "body" => %{body | "body" => Enum.flat_map(b, &with_hook_constant/1)}}]

  defp with_hook_constant(%{"type" => "call_node", "name" => k, "receiver" => nil, "arguments" => %{"arguments" => [%{"type" => t} = m]}} = c)
       when k in ["extend", "include"] and t in ["constant_read_node", "constant_path_node"] do
    made = Process.get(:rubeam_hook_constants)[{k, String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(m), "::")}] || []
    for({const, sup} <- made, do: subclass_node(const, sup, c["line"])) ++ [c]
  end

  defp with_hook_constant(n), do: [n]

  defp subclass_node(const, sup, line) do
    %{"statements" => %{"body" => [c]}} = Parser.parse_string!("class #{const} < ::#{sup}; end", "hook")
    at_line(c, line)
  end

  # `config.cache_store = :redis_cache_store`, `lookup_store(:redis_cache_store, …)`: Rails
  # requires the store's file by that name as it runs. Required here before the statement
  # that names it. (Those that need no gem are loaded with Active Support, by its patch.)
  defp cache_stores(%{"statements" => %{"body" => stmts} = b} = ast) do
    stmts =
      Enum.flat_map(stmts, fn st ->
        for name <- st |> store_names() |> Enum.uniq(), name not in ~w(file_store memory_store null_store) do
          l = st["line"]

          %{"type" => "call_node", "receiver" => nil, "name" => "require", "block" => nil, "line" => l,
            "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [
              %{"type" => "string_node", "unescaped" => "active_support/cache/#{name}", "line" => l}]}}
        end ++ [st]
      end)

    %{ast | "statements" => %{b | "body" => stmts}}
  end

  defp cache_stores(ast), do: ast

  defp store_names(%{"type" => "call_node", "name" => n, "arguments" => %{"arguments" => [arg | _]}} = c) when n in ["cache_store=", "lookup_store"] do
    case arg do
      %{"type" => "symbol_node", "unescaped" => s} -> [s]
      %{"type" => "array_node", "elements" => [%{"type" => "symbol_node", "unescaped" => s} | _]} -> [s]
      _ -> c |> Map.values() |> store_names()
    end
  end

  defp store_names(%{} = n), do: n |> Map.values() |> store_names()
  defp store_names(l) when is_list(l), do: Enum.flat_map(l, &store_names/1)
  defp store_names(_), do: []

  # the mail gem's `register_autoload :SMTP, "mail/…/smtp"`: an autoload, which it calls
  defp autoloads(%{"type" => "call_node", "receiver" => nil, "name" => "register_autoload",
                   "arguments" => %{"arguments" => [%{"type" => "symbol_node"}, %{"type" => "string_node"}]}} = n), do: %{n | "name" => "autoload"}
  defp autoloads(%{} = n), do: Map.new(n, fn {k, v} -> {k, autoloads(v)} end)
  defp autoloads(l) when is_list(l), do: Enum.map(l, &autoloads/1)
  defp autoloads(x), do: x

  # A file wrapped in `begin; old, $VERBOSE = $VERBOSE, nil; …; ensure $VERBOSE = old; end`
  # (the mail gem's parsers) is what's in it: RuBEAM gives no such warnings
  defp without_verbose(%{"type" => "statements_node", "body" => stmts} = b) do
    %{b | "body" => Enum.flat_map(stmts, fn
      %{"type" => "begin_node", "rescue_clause" => nil, "ensure_clause" => %{"statements" => %{"body" => ens}}, "statements" => %{"body" => [first | rest]}} = st ->
        if names_verbose?(first) and Enum.all?(ens, &names_verbose?/1), do: rest, else: [st]
      st -> [st]
    end)}
  end

  defp without_verbose(x), do: x

  defp names_verbose?(%{"type" => t} = n) when t in ["multi_write_node", "global_variable_write_node", "parentheses_node"], do: n |> nodes() |> Enum.any?(&(&1["name"] == "$VERBOSE"))
  defp names_verbose?(_), do: false

  # {statement with nested requires replaced by nil, [require nodes]}
  defp take_nested_requires(%{"type" => _} = st) do
    if requires?(st) do
      {st, acc} = strip_requires(st, [])
      {st, Enum.reverse(acc)}
    else
      {st, []}
    end
  end

  defp take_nested_requires(st), do: {st, []}

  # any at all? (most statements have none, and needn't be rebuilt)
  defp requires?(%{"type" => "call_node", "name" => n, "receiver" => nil}) when n in ["require", "require_relative"], do: true
  defp requires?(%{} = n), do: n |> :maps.values() |> requires?()
  defp requires?([h | t]), do: ((is_map(h) or is_list(h)) and requires?(h)) or requires?(t)
  defp requires?(_), do: false

  # what a method loads for tests (`Sidekiq.testing!`): every app would have it from the start
  @for_tests ~w(sidekiq/test_api)

  # `require "x" if RUBY_VERSION < "3.5"`: decided now (RuBEAM is Ruby 4.1)
  defp strip_requires(%{"type" => t, "predicate" => pred} = n, acc) when t in ["if_node", "unless_node"] do
    case decided(pred) do
      # a condition decided at run time (`if Loofah.html5_support?`): its
      # requires stay where they are, unloaded (a no-op at run time), as before
      nil ->
        {n, acc}

      # decided here: the taken branch's requires load; the `if` itself stays
      # (Namespaces decides it again with every constant known)
      v ->
        other = if Map.has_key?(n, "subsequent"), do: "subsequent", else: "else_clause"
        {key, skip} = if (t == "if_node") == v, do: {"statements", other}, else: {other, "statements"}
        {taken, acc} = strip_requires(n[key], acc)
        # the untaken branch's requires never run
        {untaken, _} = strip_requires(n[skip], [])
        {n |> Map.put(key, taken) |> Map.put(skip, untaken), acc}
    end
  end

  defp strip_requires(%{"type" => t} = n, acc) when t in ~w(case_node while_node until_node), do: {n, acc}

  # requires inside methods (loaded lazily in Ruby) and begin/rescue blocks
  # (`begin; require "x"; rescue LoadError; end`): loaded when found
  defp strip_requires(%{"type" => "def_node"} = n, acc) do
    outer = Process.put(:rubeam_in_def, true)
    r = strip_requires_in(n, acc, true)
    Process.put(:rubeam_in_def, outer)
    r
  end

  # a railtie's `generators do … end`, `rake_tasks do … end`: run by those
  # commands only, and what they need (Thor, Rake) isn't for a server
  defp strip_requires(%{"type" => "call_node", "receiver" => nil, "name" => name, "block" => %{"type" => "block_node"}} = n, acc)
       when name in ~w(generators rake_tasks console runner),
       do: {n, acc}

  # `on_load(:action_dispatch_system_test_case) { require … }`: for tests, which
  # load what they need themselves
  defp strip_requires(%{"type" => "call_node", "name" => "on_load", "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => hook} | _]}} = n, acc)
       when is_binary(hook) do
    if String.ends_with?(hook, ["_test_case", "_integration_test"]), do: {n, acc}, else: strip_requires_in(n, acc, false)
  end

  defp strip_requires(%{"type" => t} = n, acc) when t in ~w(rescue_node begin_node),
    do: strip_requires_in(n, acc, true)

  defp strip_requires(%{"type" => _} = n, acc) do
    case required(n) do
      nil ->
        strip_requires_in(n, acc, false)

      # Rails' command-line tooling, required by the methods that start it
      # (Engine#load_tasks, #load_generators, #load_console): it doesn't run here,
      # and compiling it would add rake, Thor, the generators and minitest to
      # every app. Run there, it raises, saying so.
      {"require", name} = req when req != nil ->
        if Process.get(:rubeam_in_def) && (tooling?(name) or name in @for_tests) do
          l = n["line"]

          msg =
            if tooling?(name),
              do: "#{name} is Rails' command-line tooling (rake tasks, generators, the console), which doesn't run under RuBEAM: " <>
                    "run it with CRuby (bin/rails, bin/rake)",
              else: "#{name} is for tests, and changes the library when it's loaded: RuBEAM loads it when a file requires it, not a method"

          {%{"type" => "call_node", "receiver" => nil, "name" => "raise", "block" => nil, "line" => l,
             "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [
               %{"type" => "constant_read_node", "name" => "LoadError", "line" => l},
               %{"type" => "string_node", "unescaped" => msg, "line" => l}]}}, acc}
        else
          {%{"type" => "nil_node", "line" => n["line"], "__require" => req}, [n | acc]}
        end

      {kind, name} ->
        {%{"type" => "nil_node", "line" => n["line"], "__require" => {kind, name}}, [n | acc]}
    end
  end

  defp strip_requires(list, acc) when is_list(list) do
    {l, acc} = Enum.map_reduce(list, acc, &strip_requires/2)
    {l, acc}
  end

  defp strip_requires(other, acc), do: {other, acc}

  @tooling ~w(rake thor irb minitest rails/generators rails/command rails/commands rails/console rails/test_unit rails/tasks)
  defp tooling?(name), do: Enum.any?(@tooling, &(name == &1 or String.starts_with?(name, &1 <> "/")))

  # requires under a condition we can't decide are optional: loaded when found
  # A file that doesn't exist here leaves `raise LoadError` in its place, so
  # `begin require "x"; found = true; rescue LoadError; end` takes the
  # fallback as in Ruby.
  defp strip_requires_in(n, acc, conditional?) do
    Enum.reduce(n, {n, acc}, fn {k, v}, {n, acc} ->
      {v2, acc2} = strip_requires(v, [])
      {v2, acc2} = if conditional? and v2 != v, do: {missing_raise(v2), Enum.map(acc2, &Map.put(&1, "__optional", true))}, else: {v2, acc2}
      {Map.put(n, k, v2), acc2 ++ acc}
    end)
  end

  defp missing_raise(%{"type" => "nil_node", "__require" => {kind, name}} = n) do
    {file, load_path} = Process.get(:rubeam_loader_at) || {"", []}

    if not loadable?(resolve(kind, name, file, load_path), load_path) do
      l = n["line"]
      msg = %{"type" => "string_node", "unescaped" => "cannot load such file -- #{name}", "line" => l}
      err = %{"type" => "constant_read_node", "name" => "LoadError", "line" => l}
      %{"type" => "call_node", "receiver" => nil, "name" => "raise", "block" => nil, "line" => l,
        "arguments" => %{"type" => "arguments_node", "arguments" => [err, msg], "line" => l}}
    else
      Map.delete(n, "__require")
    end
  end

  defp missing_raise(%{} = n), do: Map.new(n, fn {k, v} -> {k, missing_raise(v)} end)

  defp missing_raise(l) when is_list(l), do: Enum.map(l, &missing_raise/1)
  defp missing_raise(x), do: x

  # A file that's there but whose own top-level requires aren't (a gem whose C
  # extension is missing: bcrypt's `require "bcrypt_ext"`) can't load either.
  defp loadable?(path, load_path), do: load_error(path, "", load_path) == nil

  # the message of the LoadError that requiring it raises; nil when it loads
  defp load_error(nil, name, _), do: "cannot load such file -- #{name}"
  defp load_error(:builtin, _, _), do: nil
  defp load_error(:views, _, _), do: nil
  defp load_error({:shim, _}, _, _), do: nil

  defp load_error(path, _name, load_path) do
    key = {:rubeam_load_error, path}

    case Process.get(key, :none) do
      :none ->
        # cycles count as loadable
        Process.put(key, nil)

        why =
          # (what's compiled: a patch in the file's place may not need what the gem's does)
          case with({nil, _} <- RuBEAM.Native.patch(path), do: RuBEAM.Cache.read_source(path)) do
            {ok, src} when ok == :ok or is_binary(ok) ->
              if(ok == :ok, do: src, else: ok) |> Parser.parse_string!(path) |> body() |> rouge_lexers(path) |> Enum.find_value(&statement_error(&1, path, load_path))

            _ -> "cannot load such file -- #{path}"
          end

        Process.put(key, why)
        why

      why ->
        why
    end
  end

  defp statement_error(st, path, load_path) do
    case {required(st), st} do
      # (`begin; require "sentry/rake"; rescue LoadError; end`: as if Rake weren't installed)
      {{kind, name}, _} -> if tooling?(name), do: "cannot load such file -- #{name}", else: load_error(resolve(kind, name, path, load_path), name, load_path)

      # `begin; require "vips"; rescue LoadError; raise LoadError, "… requires the ruby-vips gem"; end`
      {nil, %{"type" => "begin_node", "statements" => %{"body" => sts},
              "rescue_clause" => %{"statements" => %{"body" => handler}}}} ->
        # (Rails' deprecated Redis store has a `warn` before the `raise`)
        last = Enum.drop_while(handler, &match?(%{"type" => "call_node", "name" => "warn", "receiver" => nil}, &1))
        r = with [%{"type" => "call_node", "name" => "raise", "receiver" => nil} = r] <- last, do: r
        why = is_map(r) and Enum.find_value(sts, &statement_error(&1, path, load_path))

        why && case r["arguments"] do
          %{"arguments" => [_, %{"type" => "string_node", "unescaped" => msg}]} -> msg
          _ -> why
        end

      # (rack-cache's app_engine.rb: `module MC; require "java"; … end unless defined?(…::MC)`)
      {nil, %{"type" => "unless_node", "predicate" => %{"type" => "defined_node"}, "statements" => %{"body" => sts}}} ->
        Enum.find_value(sts, &statement_error(&1, path, load_path))

      {nil, %{"type" => t, "body" => %{"body" => sts}}} when t in ["module_node", "class_node"] and is_list(sts) ->
        Enum.find_value(sts, &statement_error(&1, path, load_path))

      _ ->
        nil
    end
  end

  # An autoloaded file that can't load here is left out: naming its constant
  # raises the LoadError, as Ruby's autoload does when it gets there
  # (ActiveStorage::Transformers::ImageMagick, without mini_magick)
  defp unloadable(const, name, path, load_path) do
    if why = is_binary(path) and load_error(path, name, load_path) do
      owners = Process.get({:rubeam_autoload_in, const, name}, [""])
      full = for o <- owners, into: %{}, do: {if(o == "", do: const, else: o <> "::" <> const), why}
      Process.put(:rubeam_unloadable, Map.merge(Process.get(:rubeam_unloadable, %{}), full))
      true
    end
  end

  defp raise_unloadable(stmts) do
    case Process.delete(:rubeam_unloadable) do
      nil -> stmts
      missing -> unloadable_reads(stmts, {missing, defined_names(stmts, "", MapSet.new())}, [])
    end
  end

  # nest: the full names of the classes and modules around, innermost first. A
  # bare `Fast` in `module Images` is Images::Fast, unless one nearer is defined.
  defp unloadable_reads(%{"type" => "defined_node"} = n, _, _), do: n

  defp unloadable_reads(%{"type" => t} = n, {missing, defined} = m, nest) when t in ["constant_path_node", "constant_read_node"] do
    why =
      case RuBEAM.Compiler.Namespaces.path_name(n) do
        nil -> nil
        "::" <> name -> missing[name]
        name -> nest |> Enum.map(&(&1 <> "::" <> name)) |> Kernel.++([name]) |> Enum.find(&(is_map_key(missing, &1) or &1 in defined)) |> then(&missing[&1])
      end

    if why do
      l = n["line"]
      %{"type" => "call_node", "receiver" => nil, "name" => "raise", "block" => nil, "line" => l,
        "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [
          %{"type" => "constant_read_node", "name" => "LoadError", "line" => l}, %{"type" => "string_node", "unescaped" => why, "line" => l}]}}
    else
      Map.new(n, fn {k, v} -> {k, unloadable_reads(v, m, nest)} end)
    end
  end

  # (a definition's own name isn't a read of it)
  defp unloadable_reads(%{"constant_path" => cp} = n, m, nest) do
    inner = [definition_name(n, List.first(nest, "")) | nest]
    Map.new(n, fn
      {"constant_path", _} -> {"constant_path", cp}
      {"body", b} -> {"body", unloadable_reads(b, m, inner)}
      {k, v} -> {k, unloadable_reads(v, m, nest)}
    end)
  end

  defp unloadable_reads(%{} = n, m, nest) when not is_struct(n), do: Map.new(n, fn {k, v} -> {k, unloadable_reads(v, m, nest)} end)
  defp unloadable_reads(l, m, nest) when is_list(l), do: Enum.map(l, &unloadable_reads(&1, m, nest))
  defp unloadable_reads(x, _, _), do: x

  defp definition_name(n, outer) do
    case RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"] do
      "::" <> name -> name
      name when outer == "" -> name
      name -> outer <> "::" <> name
    end
  end

  # the full names of the classes, modules and constants the program defines
  defp defined_names(l, outer, acc) when is_list(l), do: Enum.reduce(l, acc, &defined_names(&1, outer, &2))

  defp defined_names(%{"type" => t} = n, outer, acc) when t in ["class_node", "module_node"] do
    name = definition_name(n, outer)
    defined_names(n["body"], name, MapSet.put(acc, name))
  end

  defp defined_names(%{"type" => "statements_node", "body" => b}, outer, acc), do: defined_names(b, outer, acc)
  defp defined_names(%{"type" => "constant_write_node", "name" => c}, outer, acc), do: MapSet.put(acc, if(outer == "", do: c, else: outer <> "::" <> c))
  defp defined_names(_, _, acc), do: acc

  # true or false, or nil: only known at run time
  defp decided(pred), do: with(nil <- static_version_test(pred), do: static_defined_test(pred))

  defp static_version_test(%{"type" => "call_node", "name" => op, "receiver" => %{"type" => "constant_read_node", "name" => "RUBY_VERSION"},
                             "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => v}]}})
       when op in ~w(< <= > >= == !=) do
    ours = RuBEAM.Values.globals()["RUBY_VERSION"]
    # (a comparison of strings, as Ruby makes it: `RUBY_VERSION < "3.4."`)
    case op do
      "<" -> ours < v
      "<=" -> ours <= v
      ">" -> ours > v
      ">=" -> ours >= v
      "==" -> ours == v
      "!=" -> ours != v
    end
  end

  # `if RUBY_PLATFORM == "java"`, `if RUBY_ENGINE == "jruby"`
  defp static_version_test(%{"type" => "call_node", "name" => op, "receiver" => %{"type" => "constant_read_node", "name" => c},
                             "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => v}]}})
       when op in ["==", "!="] and c in ["RUBY_PLATFORM", "RUBY_ENGINE"],
       do: (RuBEAM.Values.globals()[c] == v) == (op == "==")

  # `if Gem::Version.new(Faraday::VERSION) >= Gem::Version.new("2.0")`: the gem is the lock's
  defp static_version_test(%{"type" => "call_node", "name" => op, "receiver" => %{} = a, "arguments" => %{"arguments" => [b]}}) when op in ~w(< <= > >= ==) do
    with a when a != nil <- known_version(a), b when b != nil <- known_version(b) do
      case {RuBEAM.Gemfile.compare(a, b), op} do
        {c, "<"} -> c == :lt
        {c, "<="} -> c != :gt
        {c, ">"} -> c == :gt
        {c, ">="} -> c != :lt
        {c, "=="} -> c == :eq
      end
    end
  end

  defp static_version_test(_), do: nil

  defp known_version(%{"type" => "call_node", "name" => n, "receiver" => %{} = r, "arguments" => %{"arguments" => [v]}}) when n in ["new", "create"] do
    if RuBEAM.Compiler.Namespaces.path_name(r) in ["Gem::Version", "::Gem::Version"] do
      case v do
        %{"type" => "string_node", "unescaped" => s} -> s
        %{"type" => "constant_read_node", "name" => "RUBY_VERSION"} -> RuBEAM.Values.globals()["RUBY_VERSION"]
        %{"type" => "constant_path_node", "name" => c, "parent" => %{"type" => "constant_read_node", "name" => g}} when c in ["VERSION", "RELEASE"] -> RuBEAM.Gemfile.version(g)
        _ -> nil
      end
    end
  end

  defp known_version(_), do: nil

  # `defined?(ERB::Escape) && …`: constants are known once their files load
  # (everything loaded so far, plus builtins); nil when it depends on more
  defp static_defined_test(%{"type" => "and_node", "left" => l, "right" => r}) do
    # (`if defined?(Rails) && defined?(ActionMailer)`)
    case decided(l) do
      false -> false
      true -> decided(r)
      nil -> nil
    end
  end

  defp static_defined_test(%{"type" => "or_node", "left" => l, "right" => r}) do
    case decided(l) do
      true -> true
      false -> decided(r)
      nil -> nil
    end
  end

  # `if ChildProcess.windows?`, `Gem.win_platform?`
  defp static_defined_test(%{"type" => "call_node", "name" => n, "receiver" => %{"type" => "constant_read_node"}, "arguments" => nil}) when n in ["windows?", "win_platform?"],
    do: elem(:os.type(), 0) == :win32

  defp static_defined_test(%{"type" => "defined_node", "value" => v}) do
    v = case v do
      %{"type" => "parentheses_node", "body" => %{"body" => [inner]}} -> inner
      other -> other
    end

    case const_name(v) do
      nil ->
        nil

      name ->
        known = Process.get(:rubeam_loaded_consts, MapSet.new())
        RuBEAM.Values.core_const?(name) or MapSet.member?(known, name)
    end
  end

  # `X.const_defined?(:Y)` is `defined?(X::Y)`
  defp static_defined_test(%{"type" => "call_node", "name" => "const_defined?", "receiver" => %{"type" => rt} = r,
                     "arguments" => %{"arguments" => [%{"type" => "symbol_node"} = s]}} = c)
       when rt in ["constant_read_node", "constant_path_node"] do
    static_defined_test(%{"type" => "defined_node", "line" => c["line"],
             "value" => %{"type" => "constant_path_node", "parent" => r, "name" => s["unescaped"] || s["value"], "line" => c["line"]}})
  end

  # `if String.method_defined?(:encode)` / `unless IPAddr.method_defined?(:as_json, false)`:
  # core classes answer from their method tables; for others it's the polyfill
  # idiom, so "not defined" and the guarded definition is kept
  defp static_defined_test(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => rt} = r,
                     "arguments" => %{"arguments" => [%{"type" => "symbol_node"} = s | _]}})
       when rt in ["constant_read_node", "constant_path_node"] and m in ["method_defined?", "public_method_defined?"] do
    name = s["unescaped"] || s["value"]

    case const_name(r) do
      nil -> nil
      c -> if RuBEAM.Values.builtin?(c), do: RuBEAM.MethodTables.responds?(c, name) == true, else: false
    end
  end

  defp static_defined_test(%{"type" => "call_node", "name" => "html5_support?", "arguments" => nil}), do: true
  defp static_defined_test(%{"type" => "call_node", "name" => "!", "receiver" => %{} = p, "arguments" => nil}) do
    v = static_defined_test(p)
    if v != nil, do: not v
  end

  # (Lexxy: is Action Text's Editor there, with a block? In Rails master it is)
  defp static_defined_test(%{"type" => "call_node", "name" => "supports_editor_adapter?", "receiver" => %{"name" => "Lexxy"}, "arguments" => nil}), do: true
  defp static_defined_test(_), do: nil

  defp const_name(%{"type" => "constant_read_node", "name" => n}), do: n
  defp const_name(%{"type" => "constant_path_node", "parent" => nil, "name" => n}), do: n

  defp const_name(%{"type" => "constant_path_node", "parent" => p, "name" => n}) do
    case const_name(p) do
      nil -> nil
      pn -> pn <> "::" <> n
    end
  end

  defp const_name(_), do: nil

  # the constants a parsed file defines (full names), for static_defined_test
  defp note_constants(stmts) do
    known = Process.get(:rubeam_loaded_consts, MapSet.new())
    Process.put(:rubeam_loaded_consts, collect_consts(stmts, [], known))
  end

  defp collect_consts(%{"type" => t} = n, lex, acc) when t in ["class_node", "module_node"] do
    name = const_name(n["constant_path"]) || n["name"]

    if name do
      full = Enum.join(Enum.reverse([name | lex]), "::")
      collect_consts(n["body"], [name | lex], MapSet.put(acc, full))
    else
      acc
    end
  end

  defp collect_consts(%{"type" => "constant_write_node", "name" => name}, lex, acc),
    do: MapSet.put(acc, Enum.join(Enum.reverse([name | lex]), "::"))

  defp collect_consts(%{"type" => "def_node"}, _lex, acc), do: acc
  defp collect_consts(%{"type" => _} = n, lex, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> collect_consts(v, lex, acc) end)
  defp collect_consts(list, lex, acc) when is_list(list), do: Enum.reduce(list, acc, &collect_consts(&1, lex, &2))
  defp collect_consts(_, _lex, acc), do: acc

  defp required(%{"type" => "call_node", "receiver" => nil, "name" => n, "block" => nil,
                  "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => name}]}})
       when n in ["require", "require_relative"],
       do: {n, name}

  # `require File.join(File.dirname(__FILE__), "diffy", "format")`: a path that's known when compiling
  defp required(%{"type" => "call_node", "receiver" => nil, "name" => n, "block" => nil,
                  "arguments" => %{"arguments" => [%{"type" => "call_node", "name" => m, "receiver" => %{}} = path]}})
       when n in ["require", "require_relative"] and m in ["join", "expand_path", "+"] do
    if s = static_string(path, %{}, nil), do: {n, s}
  end

  defp required(_), do: nil

  # core classes RuBEAM implements in Ruby (Set, Time, Rational…), loaded
  # when mentioned as a constant or a conversion call (`Rational(1, 3)`);
  # repeated, since one core shim can need another. Prepended, so they're
  # defined before the program and the libraries run.
  defp core_autoloads(stmts, new, file, load_path, seen) do
    mentioned = mentioned_names(new, MapSet.new())

    libs =
      Enum.uniq(for {const, lib} <- @autoload, not MapSet.member?(seen, "shim:" <> lib), MapSet.member?(mentioned, const), do: lib)

    if libs == [] do
      stmts
    else
      # through the usual require expansion: a shim may require others
      {auto, seen} =
        Enum.reduce(libs, {[], seen}, fn lib, {acc, seen} ->
          if MapSet.member?(seen, "shim:" <> lib) do
            {acc, seen}
          else
            shim = shim_body(RuBEAM.Native.shim(lib), lib)
            {sts, seen} = expand_stmts(shim, file, load_path, MapSet.put(seen, "shim:" <> lib))
            {acc ++ sts, seen}
          end
        end)

      core_autoloads(auto ++ stmts, auto, file, load_path, seen)
    end
  end

  # constant names, plus receiver-less calls with a constant-like name
  defp mentioned_names(%{"type" => "call_node", "receiver" => nil, "name" => <<c, _::binary>> = n} = node, acc) when c in ?A..?Z,
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, n))

  defp mentioned_names(%{"type" => "call_node", "name" => "to_set"} = node, acc),
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, "to_set"))

  # what gives a Rational: `2 ** -1` (any exponent but a literal that isn't
  # negative), `3.to_r`
  defp mentioned_names(%{"type" => "call_node", "receiver" => %{} = r, "name" => n} = node, acc) when n in ["**", "pow", "to_r", "rationalize"] do
    exact? =
      case {n, node["arguments"]} do
        {"**", %{"arguments" => [%{"type" => "integer_node", "value" => v}]}} -> v < 0
        {"**", %{"arguments" => [%{"type" => "float_node"}]}} -> false
        {"**", _} -> r["type"] != "float_node"
        {"pow", %{"arguments" => [_]}} -> true
        {"pow", _} -> false
        _ -> true
      end

    node |> Map.delete("name") |> mentioned_names(if(exact?, do: MapSet.put(acc, "Rational"), else: acc))
  end

  defp mentioned_names(%{"type" => "call_node", "receiver" => nil, "name" => n} = node, acc) when n in ["caller", "caller_locations"],
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, n))

  defp mentioned_names(%{"type" => "call_node", "receiver" => %{"name" => "IO"}, "name" => "copy_stream"} = node, acc),
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, "copy_stream"))

  defp mentioned_names(%{"type" => "call_node", "receiver" => %{}, "name" => "lazy", "arguments" => nil} = node, acc),
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, "lazy"))

  # `Thread.each_caller_location { |loc| }` (ActionDispatch's route source locations)
  # (File.mtime is a Time)
  defp mentioned_names(%{"type" => "call_node", "receiver" => %{}, "name" => "mtime"} = node, acc),
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, "Time"))

  defp mentioned_names(%{"type" => "call_node", "receiver" => %{"name" => "File"}, "name" => n} = node, acc) when n in ["stat", "lstat"],
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, "File.stat"))

  defp mentioned_names(%{"type" => "constant_path_node", "parent" => %{"name" => "File"}, "name" => "Stat"} = node, acc),
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, "File.stat"))

  defp mentioned_names(%{"type" => "call_node", "name" => "each_caller_location"} = node, acc),
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, "caller_locations"))

  defp mentioned_names(%{"type" => "constant_read_node", "name" => c} = node, acc),
    do: node |> Map.delete("name") |> mentioned_names(MapSet.put(acc, c))

  defp mentioned_names(%{} = node, acc), do: Enum.reduce(node, acc, fn {_, v}, acc -> mentioned_names(v, acc) end)
  defp mentioned_names(list, acc) when is_list(list), do: Enum.reduce(list, acc, &mentioned_names/2)
  defp mentioned_names(_, acc), do: acc


  # C-extension gems with no shim: as if not installed, so optional requires
  # (`require "msgpack" rescue LoadError`) take their fallback. So do gems that
  # call C through ffi (argon2, which has_secure_password can use)
  @c_extension_gems ~w(msgpack ffi fiddle)

  # the program's ERB templates, compiled with it (RuBEAM.Views)
  defp resolve("require", "rubeam/views", _file, _load_path), do: :views

  defp resolve("require", name, file, load_path) do
    # RUBEAM_DEBUG_REQUIRE=<substring>: which file requires a name having it
    with d when is_binary(d) <- System.get_env("RUBEAM_DEBUG_REQUIRE"),
         true <- String.contains?(name, d),
         do: IO.puts(:stderr, "[require] #{name} from #{file}")

    case RuBEAM.Native.shim(name) do
      nil ->
        if hd(String.split(name, "/")) in @c_extension_gems, do: nil, else: resolve_path(name, file, load_path)

      src ->
        {:shim, src}
    end
  end

  defp resolve("require_relative", name, file, _lp) do
    path = Path.expand(with_ext(name), Path.dirname(file))
    if file?(path), do: path
  end

  defp resolve_path("/" <> _ = name, _file, _load_path) do
    path = with_ext(name)
    if file?(path), do: path
  end

  defp resolve_path(name, file, load_path) do
    file = Path.expand(file)
    dir = Path.dirname(file)
    lp = Enum.map(load_path, &Path.expand/1)

    # a script's own directory is searched too (convenience); a library's isn't,
    # as in Ruby: `require "i18n"` from active_support/i18n.rb is the gem, not itself
    library? = String.contains?(file, "/gems/") or Enum.any?(lp, &String.starts_with?(file, &1 <> "/"))
    local = if library?, do: [], else: [dir, Path.join(dir, "lib")]

    # (most files are required from many others)
    key = {:rubeam_resolved, name, local, lp}

    case Process.get(key, :none) do
      :none ->
        find = fn dirs -> dirs |> Enum.map(&Path.join(&1, with_ext(name))) |> Enum.find(&file?/1) end

        # (in a bundle the gems first: `require "puma"` from config/application.rb isn't config/puma.rb)
        if(RuBEAM.Gemfile.lock_path(), do: find.(lp) || installed_gem_file(name) || find.(local), else: find.(local ++ lp) || installed_gem_file(name))
        |> Kernel.||(stdlib_file(name))
        |> tap(&Process.put(key, &1))

      path ->
        path
    end
  end

  # Is there such a file? Looked up in its directory's listing, read once: a
  # Rails app's requires ask for thousands of paths, most of them not there
  # (each is tried in every directory of the load path), and asking the file
  # system for one takes over half a millisecond on macOS.
  defp file?(path) do
    dir = Path.dirname(path)

    names =
      case Process.get({:rubeam_dir, dir}) do
        nil ->
          names =
            case :prim_file.list_dir(dir) do
              {:ok, names} -> MapSet.new(names, &IO.chardata_to_string/1)
              _ -> MapSet.new()
            end

          tap(names, &Process.put({:rubeam_dir, dir}, &1))

        names ->
          names
      end

    MapSet.member?(names, Path.basename(path))
  end

  # Ruby's own lib dir (ipaddr, monitor, …), last
  defp stdlib_file(name) do
    with dir when dir != nil <- ruby_lib_dir(),
         path = Path.join(dir, with_ext(name)),
         true <- file?(path) do
      path
    else
      _ -> nil
    end
  end

  defp ruby_lib_dir do
    case :persistent_term.get(:rubeam_ruby_lib, :unset) do
      :unset ->
        dir =
          with ruby when ruby != nil <- System.find_executable("ruby"),
               {out, 0} <- System.cmd(ruby, ["-e", "print RbConfig::CONFIG['rubylibdir']"], stderr_to_stdout: true) do
            out
          else
            _ -> nil
          end

        :persistent_term.put(:rubeam_ruby_lib, dir)
        dir

      dir ->
        dir
    end
  rescue
    _ -> nil
  end

  # gem lookups served by the plain glob before the index is built
  @gem_globs_before_index 4

  # like Bundler's require with a Gemfile.lock, else like RubyGems': the newest
  # installed gem whose lib/ has the file
  defp installed_gem_file(name) do
    locked = RuBEAM.Gemfile.libs(gem_dirs())
    file = with_ext(name)

    cond do
      String.starts_with?(name, ".") or Path.type(name) == :absolute -> nil
      # an application's Gemfile.lock says which gems there are
      locked != nil -> (watch_gems(RuBEAM.Gemfile.incomplete(gem_dirs())); Map.get(locked_index(locked), file))
      true -> (watch_gems(gem_dirs()); newest_gem_file(file))
    end
  end

  # What's found here, or isn't, depends on the gems installed: with one more the
  # answer may be another, so the compile cache keeps which there were. (A program
  # that rescued the LoadError of a missing gem went on without it once installed.)
  defp watch_gems(dirs), do: RuBEAM.Cache.watch(for d <- dirs, of <- [["gems"], ["bundler", "gems"]], do: Path.join([d | of] ++ ["*"]))

  defp locked_index(locked) do
    with nil <- Process.get(:rubeam_locked_index) do
      index =
        for({_, _, lib} when lib != nil <- locked, do: lib)
        |> Task.async_stream(fn lib -> {lib, Path.wildcard(Path.join([lib, "**", "*.rb"]))} end, timeout: :infinity, ordered: true)
        |> Enum.reduce(%{}, fn {:ok, {lib, files}}, acc -> Enum.reduce(files, acc, &Map.put_new(&2, Path.relative_to(&1, lib), &1)) end)

      Process.put(:rubeam_locked_index, index)
      index
    end
  end

  defp newest_gem_file(file) do
    # globbing every gem's lib/ for one name costs 0.15s with a few hundred
    # gems installed, so the first few requires go that way: a program that
    # needs one or two gem files shouldn't pay for the whole index
    n = Process.get(:rubeam_gem_lookups, 0)
    Process.put(:rubeam_gem_lookups, n + 1)

    if n < @gem_globs_before_index do
      glob_gem_file(file)
    else
      case gem_index() do
        # no gems to index (`Path.wildcard` couldn't walk them): glob each time
        nil -> glob_gem_file(file)
        index -> Map.get(index, file)
      end
    end
  end

  defp glob_gem_file(file) do
    gem_dirs()
    |> Enum.flat_map(&Path.wildcard(Path.join([&1, "gems", "*", "lib", file])))
    |> Enum.max_by(&gem_version/1, &>=/2, fn -> nil end)
  end

  # %{"active_support/core_ext/string/inflections.rb" => newest installed copy},
  # walked once: the same trees the glob above looks at, so a name that isn't
  # in the index isn't in any gem. Programs that require a gem's tree (a Rails
  # app: 300+ lookups) spend 54s in the globs and ~1s here. The walks are
  # ordered, so a name in two gem directories resolves to the same gem the
  # glob picked (the first in `gems/*` order).
  defp gem_index do
    case Process.get(:rubeam_gem_index, :unset) do
      :unset ->
        index = build_gem_index()

        Process.put(:rubeam_gem_index, index)
        index

      index ->
        index
    end
  end

  defp build_gem_index do
    index =
      gem_dirs()
      |> Enum.flat_map(fn dir ->
        # one walk per gem, in parallel: the trees add up to ~30k files and a
        # walk of all of them at once is slower than many small ones
        Path.wildcard(Path.join([dir, "gems", "*"]))
        |> Task.async_stream(
          fn gem -> Path.wildcard(Path.join([gem, "lib", "**", "*"])) end,
          timeout: :infinity,
          ordered: true,
          max_concurrency: System.schedulers_online() * 2
        )
        |> Enum.flat_map(fn
          {:ok, files} -> files
          _ -> []
        end)
      end)
      |> Enum.filter(&String.ends_with?(&1, ".rb"))
      |> Enum.group_by(&gem_lib_path/1)
      |> Map.new(fn
        {nil, _} -> {nil, nil}
        {path, files} -> {path, Enum.max_by(files, &gem_version/1, &>=/2)}
      end)
      |> Map.delete(nil)

    if index == %{}, do: nil, else: index
  end

  # ".../gems/rack-3.2.4/lib/rack/request.rb" -> "rack/request.rb"
  defp gem_lib_path(path) do
    case Regex.run(~r{/gems/[^/]+/lib/(.*)$}, path) do
      [_, rel] -> rel
      nil -> nil
    end
  end

  defp gem_version(path) do
    # (…/lib/ruby/gems/4.0.0/gems/rack-3.2.4/lib/rack.rb: the last "gems")
    # (a match, not a split: GEM_PATH=/x/gems gives /x/gems/gems/rack-3.2.4)
    dir = case Regex.run(~r{^.*/gems/([^/]+)/}, path) do [_, d] -> d; nil -> "" end

    # (its platform may have a "-" of its own: sqlite3-2.12.0-arm64-darwin)
    case Regex.run(~r/-(\d+(?:\.\d+)*)(?:-(?:arm|aarch|x86|x64|universal|java|jruby|mingw|mswin)[^\/]*|-[^-]+)?$/, dir) do
      [_, v] -> v |> String.split(".") |> Enum.map(&String.to_integer/1)
      nil -> []
    end
  end

  # GEM_PATH, else what the installed ruby reports (asked once per run)
  def gem_dirs do
    case :persistent_term.get(:rubeam_gem_dirs, nil) do
      nil ->
        dirs =
          case System.get_env("GEM_PATH") do
            p when p not in [nil, ""] -> String.split(p, ":")
            _ -> ruby_gem_path()
          end

        :persistent_term.put(:rubeam_gem_dirs, dirs)
        dirs

      dirs ->
        dirs
    end
  end

  defp ruby_gem_path do
    with ruby when ruby != nil <- System.find_executable("ruby"),
         {out, 0} <- System.cmd(ruby, ["-e", "puts Gem.path"], stderr_to_stdout: true) do
      String.split(out, "\n", trim: true)
    else
      _ -> []
    end
  rescue
    _ -> []
  end

  defp with_ext(name), do: if(String.ends_with?(name, ".rb"), do: name, else: name <> ".rb")

  defp body(%{"statements" => %{"type" => "statements_node", "body" => b}}), do: b
  defp body(_), do: []
end
