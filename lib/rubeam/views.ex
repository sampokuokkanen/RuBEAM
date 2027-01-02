defmodule RuBEAM.Views do
  @moduledoc """
  ERB templates compiled with the program, not at boot.

  Rails turns each template into Ruby source when it's first rendered (Erubi)
  and `module_eval`s it into a method of the view class. Here every `.erb` file
  under the view directories (`--views DIR`, `app/views` next to the main file,
  and `app/views` of the gems the program loads from) is translated while the program is loaded, into a method of
  ActionView::Base compiled like any other; ActionView::Template uses it
  instead of compiling (shims/patches/action_view/template.after.rb).

  The text and `<%= %>` output go straight to the output buffer through
  natives (RuBEAM.Native.View), whose content is iodata: a page is a nested
  list of the template's own binaries and escaped values, joined once.

  Translation follows Erubi as Rails configures it (trim mode "-", escaping by
  the buffer), so output is byte for byte the same.

  Locals aren't known ahead: Rails compiles a template once per set of local
  names. Here a bare name the template doesn't assign (`post`) is read from
  `local_assigns` when given there, and is a method call otherwise, as in Rails.
  """
  alias RuBEAM.Parser

  @regexp ~r/<%(={1,2}|-|\#|%)?(.*?)([-=])?%>([ \t]*\r?\n)?/s
  @block_expr ~r/((\s|\))do|\{)(\s*\|[^|]*\|)?\s*\z/

  # bare names that are always the view's methods
  @never_locals ~w(output_buffer controller params request response flash session cookies local_assigns
                   raise binding block_given? lambda proc loop puts p)

  @doc "directories whose templates the program compiles"
  def dirs(main_file, opts) do
    given = Enum.map(Map.get(opts, :views, []), &Path.expand/1)
    auto = Path.join(Path.dirname(Path.expand(main_file)), "app/views")
    Enum.uniq(given ++ if(File.dir?(auto), do: [auto], else: []))
  end

  @doc """
  `app/views` of the gems on the load path or in the Gemfile.lock (Rails' engines'
  among them). Looked for when the program is compiled, not at each start: they
  aren't part of the cache's key, so a template added to an installed gem isn't
  seen until something else changes (an edited one is).
  """
  def gem_dirs(load_path) do
    locked = for {_, _, lib} when lib != nil <- RuBEAM.Gemfile.libs(RuBEAM.Loader.gem_dirs()) || [], do: lib

    for lib <- Enum.map(load_path, &Path.expand/1) ++ locked,
        Path.basename(lib) == "lib",
        dir = Path.join(Path.dirname(lib), "app/views"),
        File.dir?(dir),
        uniq: true,
        do: dir
  end

  @doc "the templates under `dirs`: [{absolute path, virtual path}]"
  def templates(dirs) do
    for dir <- dirs, path <- Path.wildcard(Path.join(dir, "**/*.erb")) |> Enum.sort() do
      rel = Path.relative_to(path, dir)
      {path, rel |> String.split(".") |> hd()}
    end
  end

  # A template writes to the buffer it's given: @output_buffer is the same one, but
  # each read of it goes to the view's state, in the process dictionary. Not in a
  # block, which `with_output_buffer` may run with another in its place, nor in a
  # template that sets either itself.
  defp given_buffer(d) do
    if sets_buffer?(d["body"]), do: d, else: Map.update!(d, "body", &from_argument/1)
  end

  @blocks ~w(block_node lambda_node def_node)
  defp from_argument(%{"type" => t} = n) when t in @blocks, do: n
  defp from_argument(%{"type" => "instance_variable_read_node", "name" => "@output_buffer"} = n), do: %{n | "type" => "local_variable_read_node", "name" => "output_buffer"}
  defp from_argument(%{} = n), do: Map.new(n, fn {k, v} -> {k, from_argument(v)} end)
  defp from_argument(l) when is_list(l), do: Enum.map(l, &from_argument/1)
  defp from_argument(x), do: x

  defp sets_buffer?(%{"type" => t, "name" => n}) when n in ["@output_buffer", "output_buffer", "output_buffer="] and t not in ["instance_variable_read_node", "local_variable_read_node"], do: true
  defp sets_buffer?(%{} = n), do: Enum.any?(n, fn {_, v} -> sets_buffer?(v) end)
  defp sets_buffer?(l) when is_list(l), do: Enum.any?(l, &sets_buffer?/1)
  defp sets_buffer?(_), do: false

  @doc "the template's method name"
  def method_name(path), do: "__tpl_" <> (:crypto.hash(:sha256, path) |> Base.encode16(case: :lower) |> binary_part(0, 16))

  @doc "statements defining the templates' methods and their table (RuBEAM::Views::METHODS)"
  def stmts(dirs, gem_dirs \\ []) do
    own = for {path, virtual} <- templates(dirs), erb = RuBEAM.Cache.read_source!(path), not declares_locals?(erb), do: {path, define(path, virtual, erb)}
    gems = for {path, virtual} <- templates(gem_dirs -- dirs), d = library(path, virtual), do: {path, d}
    tpls = own ++ gems
    defs = Enum.map(tpls, &elem(&1, 1))

    table = Enum.map_join(tpls, ", ", fn {path, _} -> "#{inspect(path)} => :#{method_name(path)}" end)

    wrapper =
      """
      module ActionView
        class Base
        end
      end
      module RuBEAM
        module Views
          METHODS = { #{table} }.freeze
        end
      end
      """
      |> Parser.parse!("rubeam/views")
      |> body()

    [base | rest] = wrapper
    [put_in(base, ["body", "body"], [put_in(hd(base["body"]["body"]), ["body"], %{"type" => "statements_node", "line" => 1, "body" => defs})]) | rest]
  end

  defp define(path, virtual, erb) do
    src = "def #{method_name(path)}(local_assigns, output_buffer, &_)\n@virtual_path = #{inspect(virtual)}\n" <> translate(erb, not text?(path)) <> "\nend\n"

    src |> Parser.parse!(path, RuBEAM.Loader.file_opts(path)) |> body() |> hd() |> given_buffer() |> locals()
  end

  # (fresh.text.erb, fresh.ja.text+phone.erb: a plain text template's values
  # aren't escaped, ActionView::Template::Handlers::ERB.escape_ignore_list)
  defp text?(path), do: path |> Path.basename() |> String.split(".") |> tl() |> Enum.any?(&(&1 |> String.split("+") |> hd() == "text"))

  # `<%# locals: (size:, color: "red") %>`: left to be compiled when it's rendered,
  # as Rails does, which gives the method those parameters (not done here yet)
  defp declares_locals?(erb), do: Regex.match?(~r/<%#\s*locals:/, erb)

  # A gem's template, or nil for one left to be compiled when it's rendered: one
  # that declares its locals, or that doesn't parse. The
  # program may never render it, so what the compiler can't do in it is an error
  # only then ("__library": Compiler.method_defs).
  defp library(path, virtual) do
    erb = RuBEAM.Cache.read_source!(path)
    if not declares_locals?(erb), do: path |> define(virtual, erb) |> Map.put("__library", true)
  rescue
    _ in [RuntimeError, ArgumentError, MatchError, RuBEAM.Parser.SyntaxError] -> nil
  end

  defp body(%{"statements" => %{"body" => b}}), do: b

  @doc """
  The app's view helpers on ActionView::Base, as Rails' `helper :all` has them
  on every controller's views (classes are closed here: there's no view class
  per controller). The app's own `…Helper` modules and the modules given to
  `helper` are included; a controller's `helper_method :x` is a view method
  calling the controller's (one Rails or a gem declares in a concern too: the
  forms' authenticity token), and so are its flash types (`alert`, `notice` and
  those given to `add_flash_types`), which Rails makes with it.
  """
  def helpers(stmts) do
    {mods, meths} = scan(stmts, [], {[], []})
    mods = Enum.uniq(mods)
    # (the app's of the same name is the one a controller has)
    meths = Enum.uniq(meths)
    meths = Enum.reject(meths, &(match?({:library, _}, &1) and elem(&1, 1) in meths))

    if mods == [] and meths == [] do
      []
    else
      src =
        "module ActionView\n  class Base\n" <>
          Enum.map_join(mods, "", &"    include ::#{&1}\n") <>
          Enum.map_join(meths, "", &helper_def/1) <>
          "  end\nend\n"

      src |> Parser.parse_string!("rubeam/views (helpers)") |> body()
    end
  end

  # (forms and csrf_meta_tags ask `defined?(protect_against_forgery?)`, which it
  # isn't in a mailer's view, or in one with no controller: false says the same)
  defp helper_def({:library, "protect_against_forgery?" = m}), do: "    def #{m} = controller.respond_to?(:#{m}, true) && controller.send(:#{m})\n"

  defp helper_def({:library, m}) do
    "    def #{m}(*a, **k, &b) = controller.respond_to?(:#{m}, true) ? controller.send(:#{m}, *a, **k, &b) : super\n"
  end

  defp helper_def(m), do: "    def #{m}(*a, **k, &b) = controller.send(:#{m}, *a, **k, &b)\n"

  defp scan(%{"type" => t} = n, path, acc) when t in ["class_node", "module_node"] do
    name = RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"]
    full = path ++ [name]
    app? = not RuBEAM.Loader.library_line?(n["line"])

    acc =
      if app? and t == "module_node" and String.ends_with?(name, "Helper"),
        do: {[Enum.join(full, "::") | elem(acc, 0)], elem(acc, 1)},
        else: acc

    acc = if not app? and full == ["ActionController", "Flash"], do: {elem(acc, 0), ["notice", "alert" | elem(acc, 1)]}, else: acc
    stmts = (n["body"] && n["body"]["body"]) || []
    acc = if app?, do: Enum.reduce(stmts, acc, &helper_call/2), else: acc

    # a concern's (`included do helper_method :signed_in? end`), the app's and the
    # libraries' (ActionController::RequestForgeryProtection, turbo-rails)
    acc =
      for %{"type" => "call_node", "receiver" => nil, "name" => "included", "block" => %{"body" => %{"body" => inc}}} <- stmts, st <- inc, reduce: acc do
        {mods, meths} = acc ->
          if app? do
            helper_call(st, acc)
          else
            {_, found} = helper_call(st, {[], []})
            {mods, Enum.map(found, &{:library, &1}) ++ meths}
          end
      end

    scan(n["body"], full, acc)
  end

  # `ActiveSupport.on_load(:action_controller_base) { helper Turbo::DriveHelper }`: a library's too
  defp scan(%{"type" => "call_node", "name" => "on_load", "arguments" => %{"arguments" => [%{"unescaped" => "action_controller" <> _} | _]},
              "block" => %{"body" => %{"body" => stmts}}}, _path, acc),
       do: Enum.reduce(stmts, acc, &helper_call/2)

  defp scan(%{} = n, path, acc), do: Enum.reduce(Map.values(n), acc, &scan(&1, path, &2))
  defp scan(l, path, acc) when is_list(l), do: Enum.reduce(l, acc, &scan(&1, path, &2))
  defp scan(_, _, acc), do: acc

  defp helper_call(%{"type" => "call_node", "receiver" => nil, "name" => "helper", "arguments" => %{"arguments" => args}}, {mods, meths}) do
    {Enum.reverse(for(a <- args, m = RuBEAM.Compiler.Namespaces.path_name(a), do: m)) ++ mods, meths}
  end

  defp helper_call(%{"type" => "call_node", "receiver" => nil, "name" => n, "arguments" => %{"arguments" => args}}, {mods, meths})
       when n in ["helper_method", "add_flash_types"] do
    {mods, Enum.reverse(for(%{"type" => "symbol_node", "unescaped" => m} <- args, do: m)) ++ meths}
  end

  # `helper_method :view_cache_dependencies if respond_to?(:helper_method)` (AbstractController::Caching)
  defp helper_call(%{"type" => "if_node", "predicate" => %{"type" => "call_node", "receiver" => nil, "name" => "respond_to?",
                     "arguments" => %{"arguments" => [%{"unescaped" => m}]}}, "statements" => %{"body" => stmts}}, acc) when m in ["helper_method", "helper"],
       do: Enum.reduce(stmts, acc, &helper_call/2)

  defp helper_call(_, acc), do: acc

  # --- ERB to Ruby, as Erubi (with ActionView's handler) --------------------
  @doc "Ruby source writing the template's output to @output_buffer"
  def translate(erb, escape \\ true) do
    {src, pos, _bol} =
      Regex.scan(@regexp, erb, return: :index)
      |> Enum.reduce({[], 0, true}, fn [{s, l} | groups], {src, pos, bol} ->
        [indicator, code, tailch, rspace] = Enum.map(pad(groups, 4), &part(erb, &1))
        text = binary_part(erb, pos, s - pos)
        ch = if indicator, do: binary_part(indicator, 0, 1)

        {text, lspace} = if ch == "=", do: {text, nil}, else: lspace(text, bol)

        src = add_text(src, text)

        src =
          case ch do
            "=" ->
              rspace = if tailch not in [nil, ""], do: nil, else: rspace
              src |> add_expression(if(escape, do: indicator, else: "=="), code, s) |> add_text(rspace || "")

            c when c in [nil, "-"] ->
              if lspace && rspace,
                do: add_code(src, code),
                else: src |> add_text(lspace || "") |> add_code(code) |> add_text(rspace || "")

            "#" ->
              if lspace && rspace, do: src, else: src |> add_text(lspace || "") |> add_text(rspace || "")

            "%" ->
              add_text(src, "#{lspace}<%#{code}#{tailch}%>#{rspace}")
          end

        {src, s + l, rspace}
      end)

    rest = binary_part(erb, pos, byte_size(erb) - pos)
    src |> add_text(rest) |> Enum.reverse() |> Enum.join() |> Kernel.<>("\n@output_buffer")
  end

  defp pad(groups, n), do: groups ++ List.duplicate({-1, 0}, n - length(groups))
  defp part(_, {-1, _}), do: nil
  defp part(_, {_, 0}), do: ""
  defp part(s, {i, l}), do: binary_part(s, i, l)

  # leading whitespace of a statement tag alone on its line (Erubi's lspace)
  defp lspace("", bol), do: {"", if(bol, do: "")}

  defp lspace(text, bol) do
    cond do
      String.ends_with?(text, "\n") ->
        {text, ""}

      true ->
        case :binary.matches(text, "\n") do
          [] ->
            if bol && Regex.match?(~r/\A[ \t]*\z/, text), do: {"", text}, else: {text, nil}

          ms ->
            {i, _} = List.last(ms)
            s = binary_part(text, i + 1, byte_size(text) - i - 1)
            if Regex.match?(~r/\A[ \t]*\z/, s), do: {binary_part(text, 0, i + 1), s}, else: {text, nil}
        end
    end
  end

  defp add_text(src, ""), do: src
  defp add_text(src, text), do: ["__native__(:View, :text, @output_buffer, #{ruby_str(text)})\n" | src]

  defp add_expression(src, indicator, code, at) do
    cond do
      Regex.match?(@block_expr, code) ->
        op = if indicator == "==", do: "safe_expr_append=", else: "append="
        ["@output_buffer.#{op} #{code}\n" | src]

      indicator == "==" ->
        ["@output_buffer.safe_expr_append=(#{code}\n)\n" | src]

      true ->
        # (the value goes through the buffer's `<<` only when the native can't
        # write it: an object with its own to_s; in a method, `__out`, for less code at each)
        v = "__erb_v#{at}"
        ["(#{v} = (#{code}\n)\n__native__(:View, :out, @output_buffer, #{v}) || __out(@output_buffer, #{v}))\n" | src]
    end
  end

  defp add_code(src, code), do: [code <> "\n" | src]

  defp ruby_str(text) do
    "\"" <>
      (text
       |> String.replace("\\", "\\\\")
       |> String.replace("\"", "\\\"")
       |> String.replace("\#{", "\\\#{")
       |> String.replace("\n", "\\n")
       |> String.replace("\r", "\\r")
       |> String.replace("\t", "\\t")) <> "\""
  end

  # --- locals --------------------------------------------------------------
  # a bare name the template doesn't assign: `local_assigns[:post]` when given.
  # Each name is looked up once, at the top (`__lk_post = local_assigns.key?(:post)`,
  # `__lv_post = local_assigns[:post]`), and a use is `__lk_post ? __lv_post : post`:
  # a row's `post` was looked up four times. By natives: a call's code, for whatever
  # `local_assigns` might be, was most of a small template.
  defp locals(%{"type" => "def_node"} = d) do
    body = locals_in(d["body"])
    names = body |> used_locals(MapSet.new()) |> Enum.sort()
    l = d["line"]
    la = %{"type" => "local_variable_read_node", "name" => "local_assigns", "line" => l}

    heads =
      Enum.flat_map(names, fn n ->
        sym = &%{"type" => "symbol_node", "unescaped" => &1, "line" => l}

        send = fn native ->
          args = %{"type" => "arguments_node", "arguments" => [sym.("View"), sym.(native), la, sym.(n)], "line" => l}
          %{"type" => "call_node", "receiver" => nil, "name" => "__native__", "arguments" => args, "block" => nil, "safe_navigation" => false, "line" => l}
        end

        [
          %{"type" => "local_variable_write_node", "name" => "__lk_" <> n, "value" => send.("given"), "line" => l},
          %{"type" => "local_variable_write_node", "name" => "__lv_" <> n, "value" => send.("local"), "line" => l}
        ]
      end)

    %{d | "body" => update_in(body, ["body"], &(heads ++ &1))}
  end

  defp used_locals(%{"__view_local" => n} = node, acc), do: used_locals(Map.delete(node, "__view_local"), MapSet.put(acc, n))
  defp used_locals(%{} = n, acc), do: Enum.reduce(Map.values(n), acc, &used_locals/2)
  defp used_locals(l, acc) when is_list(l), do: Enum.reduce(l, acc, &used_locals/2)
  defp used_locals(_, acc), do: acc

  # `defined?(kind)`: a local when it's given, else what the name is without one
  defp locals_in(%{"type" => "defined_node", "value" => %{"type" => "parentheses_node", "body" => %{"body" => [inner]}}} = d), do: locals_in(%{d | "value" => inner})

  defp locals_in(%{"type" => "defined_node", "value" => v} = d) do
    case locals_in(v) do
      %{"__view_local" => _} = local -> put_in(local, ["statements", "body"], [%{"type" => "string_node", "unescaped" => "local-variable", "line" => d["line"]}]) |> put_in(["subsequent", "statements", "body"], [d])
      v -> %{d | "value" => v}
    end
  end

  defp locals_in(%{"type" => "call_node", "receiver" => nil, "arguments" => nil, "block" => nil, "name" => n} = c) do
    if Regex.match?(~r/\A[a-z_][A-Za-z0-9_]*\z/, n) and n not in @never_locals and not String.starts_with?(n, "__"),
      do: local_or_call(n, c),
      else: c
  end

  defp locals_in(%{} = n), do: Map.new(n, fn {k, v} -> {k, locals_in(v)} end)
  defp locals_in(l) when is_list(l), do: Enum.map(l, &locals_in/1)
  defp locals_in(x), do: x

  defp local_or_call(n, call) do
    l = call["line"]

    %{
      "type" => "if_node",
      "line" => l,
      "__view_local" => n,
      "predicate" => %{"type" => "local_variable_read_node", "name" => "__lk_" <> n, "line" => l},
      "statements" => %{"type" => "statements_node", "body" => [%{"type" => "local_variable_read_node", "name" => "__lv_" <> n, "line" => l}], "line" => l},
      "subsequent" => %{"type" => "else_node", "line" => l, "statements" => %{"type" => "statements_node", "body" => [call], "line" => l}}
    }
  end
end
