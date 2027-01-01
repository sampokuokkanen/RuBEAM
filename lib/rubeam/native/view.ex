defmodule RuBEAM.Native.View do
  require RuBEAM.PD, as: PD
  @moduledoc """
  Output of compiled ERB templates (RuBEAM.Views): the output buffer's
  content is iodata, kept as the `@raw_buffer` of an ActionView::OutputBuffer
  (a RuBEAM::Holder, so every copy of the buffer is the same one). Appending
  nests the old content in a new two-element list (a proper list: Ruby code
  may hold it), and the page is joined once, when it's read as a string.
  """
  alias RuBEAM.Obj

  @raw :"@raw_buffer"

  @doc "template text, as is"
  def text(%Obj{ivars: %{__holder__: id}}, bin) do
    st = PD.get(id)
    PD.put(id, %{st | @raw => [st[@raw], bin]})
    nil
  end

  @doc """
  `<%= v %>`: v escaped unless it's html safe; true when written. An object
  whose to_s is its own (anything but strings, numbers, symbols, nil and
  booleans) is left to the buffer's `<<`: false.
  """
  def out(_buf, nil), do: true
  def out(buf, v) when is_binary(v), do: put(buf, escape(v))
  def out(buf, v) when is_integer(v), do: put(buf, Integer.to_string(v))
  def out(buf, {:sym, s}), do: put(buf, escape(s))
  def out(buf, true), do: put(buf, "true")
  def out(buf, false), do: put(buf, "false")
  def out(buf, %Obj{class: "ActiveSupport::SafeBuffer", ivars: %{__value__: v} = iv}) when is_binary(v) and not is_map_key(iv, :"@html_unsafe"), do: put(buf, v)

  # another buffer (`<%= capture { } %>` returning one): its content as it is
  def out(buf, %Obj{class: "ActionView::OutputBuffer", ivars: %{__holder__: id}}), do: put(buf, PD.get(id)[@raw])
  def out(_buf, _), do: false

  defp put(%Obj{ivars: %{__holder__: id}}, io) do
    st = PD.get(id)
    PD.put(id, %{st | @raw => [st[@raw], io]})
    true
  end

  @hwia "ActiveSupport::HashWithIndifferentAccess"

  @doc "whether a template is given a local of this name"
  def given({:hash, pairs}, name), do: List.keymember?(pairs, name, 0)
  def given({:mhash, m, _}, name), do: is_map_key(m, name)
  def given(%Obj{class: @hwia, ivars: %{__value__: h}}, {:sym, name}), do: given(h, name)
  def given(nil, _), do: false
  def given(other, _), do: RuBEAM.RubyError.raise!("TypeError", "a template's locals are a Hash, not #{RuBEAM.Values.class_of(other)}")

  @doc "the local's value, or nil"
  def local({:hash, pairs}, name), do: (case List.keyfind(pairs, name, 0) do {_, v} -> v; nil -> nil end)
  def local({:mhash, m, _}, name), do: Map.get(m, name)
  def local(%Obj{class: @hwia, ivars: %{__value__: h}}, {:sym, name}), do: local(h, name)
  def local(_, _), do: nil

  @doc "a buffer's content as one string"
  def join(io) when is_binary(io), do: io
  def join(io), do: IO.iodata_to_binary(io)

  @doc "is the content empty"
  def empty(io), do: IO.iodata_length(io) == 0

  @doc "a string with & < > \" ' escaped (ERB::Util.html_escape)"
  # (one pass over the bytes, unchanged runs kept as sub-binaries, as Plug.HTML
  # does: `:binary.match` with a list compiled its pattern on every call, 1.4 µs
  # for a title). The VM's own search, with its pattern kept, is 2 to 2.8 times as fast in a long text, and slower in a short one
  def escape(s) when is_binary(s) and byte_size(s) > 48, do: s |> :binary.matches(special()) |> esc_at(s, 0, [])
  def escape(s) when is_binary(s), do: esc(s, s, 0, 0, [])

  defp special do
    with nil <- :persistent_term.get({__MODULE__, :special}, nil),
      do: RuBEAM.Once.put({__MODULE__, :special}, :binary.compile_pattern(["<", ">", "&", "\"", "'"]))
  end

  defp esc_at([], s, 0, []), do: s
  defp esc_at([], s, from, acc), do: IO.iodata_to_binary([acc | binary_part(s, from, byte_size(s) - from)])
  defp esc_at([{at, _} | more], s, from, acc), do: esc_at(more, s, at + 1, [acc, binary_part(s, from, at - from) | ent(:binary.at(s, at))])

  defp esc(<<c, rest::binary>>, orig, from, len, acc) when c in [?&, ?<, ?>, ?", ?'],
    do: esc(rest, orig, from + len + 1, 0, [acc, binary_part(orig, from, len) | ent(c)])

  defp esc(<<_, rest::binary>>, orig, from, len, acc), do: esc(rest, orig, from, len + 1, acc)
  defp esc(<<>>, orig, 0, _, []), do: orig
  defp esc(<<>>, orig, from, len, acc), do: IO.iodata_to_binary([acc | binary_part(orig, from, len)])

  # LookupContext#formats= and AbstractRenderer#prepend_formats run per render,
  # on every registered format (35 symbols): deduplicating and validating that
  # list took 3 us each time, and the lists repeat from render to render. Kept in
  # Memo, keyed by the lists: a hit is an ETS lookup.

  @doc "`formats | current` (prepend_formats), kept"
  def formats_union(formats, current) when is_list(formats) and is_list(current) do
    key = {formats, current}

    case RuBEAM.Native.Memo.get(:formats_union, key) do
      {:sym, "__missing__"} -> RuBEAM.Native.Memo.put(:formats_union, key, RuBEAM.Builtins.uniq_list(formats ++ current))
      found -> found
    end
  end

  @doc "formats= on `values`: its deduplicated list once validated (formats_keep), or nil"
  # (one format: there are only so many of those)
  def formats_known([{:sym, _} = format] = values) do
    case :persistent_term.get({__MODULE__, :format, format}, nil) do
      nil -> formats_kept(values)
      _ -> values
    end
  end

  def formats_known(values), do: formats_kept(values)

  defp formats_kept(values) when is_list(values) do
    case RuBEAM.Native.Memo.get(:formats, values) do
      {:sym, "__missing__"} -> nil
      found -> found
    end
  end

  defp formats_kept(_), do: nil

  @doc "Array#uniq (LookupContext#formats=)"
  def uniq(xs) when is_list(xs), do: RuBEAM.Builtins.uniq_list(xs)

  @doc "keeps formats= on `values` (validated): `found`"
  def formats_keep([{:sym, _} = format] = values, values) do
    RuBEAM.Once.put({__MODULE__, :format, format}, true)
    values
  end

  def formats_keep(values, found) when is_list(values) and is_list(found), do: RuBEAM.Native.Memo.put(:formats, values, found)

  # --- Mime::Mimes#valid_symbols? --------------------------------------------
  @doc """
  Whether every one of `xs` is in `known` (Mime::Mimes#valid_symbols?, which
  LookupContext#formats= asks per render, with every registered format: 35
  calls of Set#include? took 14 us). Keyed by phash2: a small map compares a
  new key with every key in it, slow for {:sym, binary} tuples.
  """
  def all_in(xs, known) when is_list(xs) and is_list(known) do
    cond do
      xs == known -> true
      length(xs) <= 4 -> Enum.all?(xs, &:lists.member(&1, known))
      true ->
        seen = Enum.reduce(known, %{}, fn k, seen -> Map.update(seen, :erlang.phash2(k), [k], &[k | &1]) end)
        Enum.all?(xs, fn x -> h = :erlang.phash2(x); match?(%{^h => _}, seen) and :lists.member(x, seen[h]) end)
    end
  end

  # --- render's options --------------------------------------------------------
  # (what may go with a text and has nothing to do with how it's rendered)
  @with_text for k <- ~w(status content_type location), do: {:sym, k}

  @doc "the text of `render plain:` or `body:` with nothing else that a view or a layout would need, or nil"
  def text_only({:hash, pairs}), do: text_only(pairs, nil, nil)
  def text_only(_), do: nil

  defp text_only([{{:sym, "plain"}, s} | rest], _, body) when is_binary(s), do: text_only(rest, s, body)
  defp text_only([{{:sym, "body"}, s} | rest], plain, _) when is_binary(s), do: text_only(rest, plain, s)
  defp text_only([{k, _} | rest], plain, body) when k in @with_text, do: text_only(rest, plain, body)
  defp text_only([], plain, body), do: body || plain
  defp text_only(_, _, _), do: nil

  @doc "whether render's options are normalized already: no HTML to escape, no status to look up, no text but Strings"
  def normalized({:hash, pairs}), do: normalized(pairs)
  def normalized([{{:sym, k}, _} | _]) when k in ["html", "status"], do: false
  def normalized([{{:sym, k}, v} | _]) when k in ["plain", "body"] and not is_binary(v), do: false
  def normalized([_ | rest]), do: normalized(rest)
  def normalized([]), do: true
  def normalized(_), do: false

  @doc "whether the options have any of the keys"
  def any_key({:hash, pairs}, keys) when is_list(keys), do: Enum.any?(pairs, fn {k, _} -> :lists.member(k, keys) end)
  def any_key(_, _), do: true

  @doc "whether it can be an action's name: it has no slash"
  def no_slash(name) when is_binary(name), do: :binary.match(name, "/") == :nomatch

  # --- LookupContext#find -----------------------------------------------------
  # What a template search found, for every process: persistent terms, as a
  # template is large and read without copying. Each is kept with the version
  # it was found at; clearing a resolver's cache makes a new version, and what
  # was kept before is found again, and replaced, when next asked for.
  # Names can come from outside (`render params[:page]`), so only so many are kept.
  @templates_max 10_000

  defp templates do
    case :persistent_term.get({__MODULE__, :templates}, nil) do
      nil -> RuBEAM.Once.put({__MODULE__, :templates}, :atomics.new(2, signed: false))
      a -> a
    end
  end

  def templates_version, do: :atomics.get(templates(), 1)
  def templates_cleared, do: (:atomics.add(templates(), 1, 1); nil)

  @doc "the template kept for a search (nil: it found none), or :__missing__"
  def template_found(paths, details, name, prefixes, partial, keys, formats) do
    case :persistent_term.get({__MODULE__, :template, paths, details, name, prefixes, partial, keys, formats}, nil) do
      {version, found} -> if version == templates_version(), do: found, else: {:sym, "__missing__"}
      nil -> {:sym, "__missing__"}
    end
  end

  @doc "keeps what a search begun at `version` found; returns it"
  def template_keep(version, paths, details, name, prefixes, partial, keys, formats, found) do
    key = {__MODULE__, :template, paths, details, name, prefixes, partial, keys, formats}

    cond do
      version != templates_version() or not RuBEAM.Native.Memo.plain?({name, prefixes, partial, keys, formats}) ->
        :ok

      :persistent_term.get(key, nil) != nil ->
        :persistent_term.put(key, {version, RuBEAM.Native.SharedMap.share(found)})

      :atomics.get(templates(), 2) < @templates_max ->
        :atomics.add(templates(), 2, 1)
        RuBEAM.Once.put(key, {version, RuBEAM.Native.SharedMap.share(found)})

      true ->
        :ok
    end

    found
  end

  # --- Http::Utils.check_param_encoding ---------------------------------------
  @doc "is every string in these parameters valid UTF-8, with nothing in them but plain values"
  def all_valid(s) when is_binary(s), do: String.valid?(s)
  def all_valid({:sym, _}), do: true
  def all_valid(x) when is_atom(x) or is_number(x), do: true
  def all_valid({:hash, pairs}), do: Enum.all?(pairs, fn {k, v} -> all_valid(k) and all_valid(v) end)
  def all_valid(l) when is_list(l), do: Enum.all?(l, &all_valid/1)
  def all_valid(_), do: false

  # --- AbstractController::Rendering#view_assigns ------------------------------
  @doc "the object's ivars but the protected ones, by name without the @"
  def assigns(%Obj{ivars: iv}, protected) when is_list(protected) do
    names = protected_names(protected)

    {:hash,
     for {k, v} <- RuBEAM.Holder.state(iv), not is_map_key(names, k), "@" <> name <- [Atom.to_string(k)] do
       {name, v}
     end}
  end

  # (nearly always the same constant)
  defp protected_names(protected) do
    case :persistent_term.get({__MODULE__, :protected}, nil) do
      {^protected, names} -> names
      nil -> elem(RuBEAM.Once.put({__MODULE__, :protected}, {protected, names_map(protected)}), 1)
      _ -> names_map(protected)
    end
  end

  defp names_map(protected), do: Map.new(protected, fn {:sym, s} -> {String.to_atom(s), true} end)

  # --- ActionView::Base#assign --------------------------------------------------
  @doc "sets the view's ivars of those names, in one write; false when a name isn't one the program has"
  def assign(%Obj{} = view, {:hash, pairs}) do
    case ivars(pairs, []) do
      false -> false
      kvs -> (RuBEAM.Holder.put_many(view, Map.new(kvs)); true)
    end
  end

  def assign(_, _), do: false

  defp ivars([], acc), do: acc

  defp ivars([{name, v} | rest], acc) when is_binary(name) do
    if word?(name), do: ivars(rest, [{String.to_existing_atom("@" <> name), v} | acc]), else: false
  rescue
    ArgumentError -> false
  end

  defp ivars(_, _), do: false

  defp word?(<<c, rest::binary>>) when c in ?a..?z or c in ?A..?Z or c == ?_, do: word_rest?(rest)
  defp word?(_), do: false
  defp word_rest?(<<c, rest::binary>>) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c == ?_, do: word_rest?(rest)
  defp word_rest?(rest), do: rest == ""

  # --- a partial collection ------------------------------------------------
  @doc """
  Renders `items` with the view's compiled template method `method` into the
  buffer the view already writes to: per item, the three locals (`as`, its
  counter, its iteration) and a direct call of the template's function
  (shims/patches/action_view/renderer/collection_renderer.after.rb). The
  iteration's index is kept as PartialIteration#iterate! keeps it. Returns
  true, or nil when the template isn't a compiled function of the view's class.
  """
  def run_collection(%Obj{mod: m} = view, method, buffer, items, {:hash, _} = locals, as, counter, iter, %Obj{} = iteration)
      when m != nil and is_binary(method) and is_list(items) do
    fun = String.to_atom("rb_" <> method)

    if RuBEAM.Runtime.exported?(m, fun) do
      Enum.reduce(items, {view, locals, iteration, 0}, fn item, {view, {:hash, pairs}, it, i} ->
        it = RuBEAM.Holder.put(it, :"@index", i)
        pairs = pairs |> RuBEAM.Values.h_put(as, item) |> RuBEAM.Values.h_put(counter, i) |> RuBEAM.Values.h_put(iter, it)

        view =
          case apply(m, fun, [view, [{:hash, pairs}, buffer], nil, nil]) do
            {_, %Obj{} = v, _} -> v
            _ -> view
          end

        {view, {:hash, pairs}, it, i + 1}
      end)

      true
    end
  end

  def run_collection(_, _, _, _, _, _, _, _, _), do: nil

  # --- TagBuilder#tag_options ----------------------------------------------
  # The attributes of a tag (` class="a" href="/x"`) as Rails writes them
  # (actionview/lib/action_view/helpers/tag_helper.rb, tag_options and
  # append_tag_option), for keys that are symbols or strings and values that
  # are strings, SafeBuffers, symbols, integers, booleans or nil. Anything else
  # (a Hash for data:/aria:, an Array or Set, another object, a name that needs
  # escaping) answers :__rubeam_fallback__ and Rails does it. 5 µs of a
  # link_to's 8 were this.

  @fallback {:sym, "__rubeam_fallback__"}

  @doc "TAG_TYPES as a map, read by tag_options from then on (once, when tag_helper.rb loads)"
  # (a native takes a large Hash, Values.mh, as it is: TAG_TYPES is one, and
  # its pairs would be made again on every call)
  def load_tag_types({:mhash, m, _}), do: (:persistent_term.put({__MODULE__, :tag_types}, m); nil)
  def load_tag_types({:hash, pairs}), do: (:persistent_term.put({__MODULE__, :tag_types}, Map.new(pairs)); nil)

  @doc "the attributes string, nil when there are none, or :__rubeam_fallback__"
  def tag_options({:mhash, _, _} = h, escape, types), do: tag_options(RuBEAM.Values.hn(h), escape, types)
  def tag_options({:hash, []}, _escape, _types), do: nil

  def tag_options({:hash, pairs}, escape, types_h) when elem(types_h, 0) in [:hash, :mhash] do
    # (the list is 106 pairs, and most attributes aren't in it: a scan per attribute)
    types =
      :persistent_term.get({__MODULE__, :tag_types}, nil) ||
        case types_h do
          {:mhash, m, _} -> m
          {:hash, l} -> Map.new(l)
        end

    try do
      case Enum.reduce(pairs, [], fn {k, v}, acc -> tag_option(k, v, escape, types, acc) end) do
        [] -> nil
        out -> IO.iodata_to_binary(out)
      end
    catch
      :fallback -> @fallback
    end
  end

  def tag_options(_, _, _), do: @fallback

  @doc """
  TagBuilder#content_tag_string's string (`<a href="/x">text</a>`) for a tag
  name and content of the common kinds, or :__rubeam_fallback__ (a textarea,
  whose content starts with a newline, or content of another kind)
  """
  def content_tag(name, content, options, escape, types) do
    with n when is_binary(n) <- tag_name(name),
         c when is_binary(c) or is_list(c) <- tag_content(content, escape),
         o when is_binary(o) <- tag_attrs(options, escape, types) do
      IO.iodata_to_binary([?<, n, o, ?>, c, "</", n, ?>])
    else
      _ -> @fallback
    end
  end

  @doc """
  link_to's string for a text and a String to link to, with the attributes of html_options as symbols (or as
  strings) and then the href; nil for what Rails does with more: `remote`, `method`, an href of its own, a text
  or a value of another kind
  """
  def link(name, url, options) when is_binary(url) do
    with pairs when is_list(pairs) <- link_options(options),
         c when is_binary(c) or is_list(c) <- tag_content(if(name in [nil, false], do: url, else: name), true),
         types when types != nil <- :persistent_term.get({__MODULE__, :tag_types}, nil) do
      try do
        IO.iodata_to_binary(["<a", Enum.reduce(pairs, [], fn {k, v}, acc -> tag_option(k, v, true, types, acc) end), " href=\"", escape(url), "\">", c, "</a>"])
      catch
        :fallback -> nil
      end
    else
      _ -> nil
    end
  end

  def link(_, _, _), do: nil

  defp link_options(nil), do: []
  defp link_options({:hash, [{{:sym, _}, _} | _] = pairs}), do: if(Enum.all?(pairs, &match?({{:sym, k}, _} when k not in ~w(remote method href data-remote), &1)), do: for({{:sym, k}, v} <- pairs, do: {k, v}))
  defp link_options({:hash, pairs}) when is_list(pairs), do: if(Enum.all?(pairs, &match?({k, _} when is_binary(k) and k not in ~w(remote method href data-remote), &1)), do: pairs)
  defp link_options(_), do: nil

  @doc "a SafeBuffer of a plain string, made from an empty one; nil for a string that's an object"
  def safe(s, %{ivars: %{__value__: ""} = iv} = empty) when is_binary(s), do: %{empty | ivars: %{iv | __value__: s}}
  def safe(_, _), do: nil

  @doc "`/\\A[a-zA-Z][^\\s\\/>]*\\z/.match?(name)`, or :__rubeam_fallback__ for what isn't a String or a Symbol"
  def html5_tag_name({:sym, n}) when is_binary(n), do: html5_tag_name(n)
  def html5_tag_name(<<c, rest::binary>>) when c in ?a..?z or c in ?A..?Z, do: tag_rest?(rest)
  def html5_tag_name(n) when is_binary(n), do: false
  def html5_tag_name(_), do: @fallback

  defp tag_rest?(<<c, _::binary>>) when c in [?\s, ?\t, ?\n, ?\v, ?\f, ?\r, ?/, ?>], do: false
  defp tag_rest?(<<_, rest::binary>>), do: tag_rest?(rest)
  defp tag_rest?(<<>>), do: true

  defp tag_name({:sym, n}) when is_binary(n), do: tag_name(n)
  defp tag_name("textarea"), do: nil
  defp tag_name(n) when is_binary(n), do: n
  defp tag_name(_), do: nil

  defp tag_attrs(nil, _, _), do: ""

  defp tag_attrs(o, escape, types) do
    case tag_options(o, escape, types) do
      nil -> ""
      s when is_binary(s) -> s
      _ -> nil
    end
  end

  # (as `escape && content.present?` then unwrapped_html_escape, or "#{content}")
  defp tag_content(nil, _), do: ""
  defp tag_content(s, escape) when is_binary(s), do: if(escape, do: escape(s), else: s)
  defp tag_content({:sym, s}, escape) when is_binary(s), do: tag_content(s, escape)
  defp tag_content(i, _) when is_integer(i), do: Integer.to_string(i)

  defp tag_content(%Obj{class: "ActiveSupport::SafeBuffer", ivars: %{__value__: s} = iv}, escape) when is_binary(s),
    do: if(escape and is_map_key(iv, :"@html_unsafe"), do: escape(s), else: s)

  defp tag_content(_, _), do: nil

  defp tag_option(_k, nil, _escape, _types, acc), do: acc

  # `data: { product_id: 5 }`, `aria: { label: "x" }` and any other Hash but a class's: an attribute for each
  defp tag_option(k, {:hash, pairs}, escape, types, acc) when is_list(pairs) do
    if match?(%{^k => {:sym, "class"}}, types), do: throw(:fallback)
    name = key_name(k)

    Enum.reduce(pairs, acc, fn
      {_, nil}, acc -> acc
      {k, v}, acc -> [acc, " " | attr(name <> "-" <> dashed(key_name(k)), v, escape)]
    end)
  end

  defp tag_option(k, v, escape, types, acc) do
    name = key_name(k)

    case types do
      %{^k => {:sym, "boolean"}} ->
        cond do
          v == false -> acc
          name == "hidden" and (is_binary(v) or match?({:sym, _}, v)) -> [acc, " " | attr(name, v, escape)]
          true -> [acc, " ", name, "=\"", name, "\""]
        end

      _ ->
        [acc, " " | attr(name, v, escape)]
    end
  end

  defp key_name({:sym, n}) when is_binary(n), do: blank_key(n)
  defp key_name(n) when is_binary(n), do: blank_key(n)
  defp key_name(_), do: throw(:fallback)

  defp dashed(n), do: if(:binary.match(n, "_") == :nomatch, do: n, else: :binary.replace(n, "_", "-", [:global]))

  # (a blank name is skipped by Rails: rare enough to leave to it)
  defp blank_key(n), do: if(String.trim(n) == "", do: throw(:fallback), else: n)

  defp attr(name, v, escape) do
    name = if escape and not xml_name_safe(name), do: throw(:fallback), else: name
    [name, "=\"", attr_value(v, escape), "\""]
  end

  defp attr_value(v, escape) when is_binary(v), do: if(escape, do: escape(v), else: quot(v))
  defp attr_value({:sym, s}, escape) when is_binary(s), do: attr_value(s, escape)
  defp attr_value(i, _) when is_integer(i), do: Integer.to_string(i)
  defp attr_value(true, _), do: "true"
  defp attr_value(false, _), do: "false"

  # a SafeBuffer: already safe (unless marked unsafe), so only its quotes
  defp attr_value(%Obj{class: "ActiveSupport::SafeBuffer", ivars: %{__value__: s} = iv}, escape) when is_binary(s),
    do: if(escape and is_map_key(iv, :"@html_unsafe"), do: escape(s), else: quot(s))

  defp attr_value(_, _), do: throw(:fallback)

  defp quot(s), do: if(String.contains?(s, "\""), do: String.replace(s, "\"", "&quot;"), else: s)

  @doc """
  Whether an attribute or tag name is plainly safe: ASCII letters, `@ : _`
  first, then also digits, `-` and `.` (the ASCII part of ERB::Util's
  SAFE_XML_TAG_NAME_REGEXP). false sends anything else to the regexp.
  """
  def xml_name_safe(<<c, rest::binary>>) when c in ?a..?z or c in ?A..?Z or c in [?@, ?:, ?_], do: xml_follow(rest)
  def xml_name_safe(_), do: false

  defp xml_follow(<<c, rest::binary>>) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?@, ?:, ?_, ?-, ?.], do: xml_follow(rest)
  defp xml_follow(<<>>), do: true
  defp xml_follow(_), do: false

  @doc "CGI.escapeHTML of a string or a String subclass's value (a SafeBuffer); nil for anything else"
  def escape_html(s) when is_binary(s), do: escape(s)
  def escape_html(%RuBEAM.Obj{ivars: %{__value__: s}}) when is_binary(s), do: escape(s)
  def escape_html(_), do: nil

  defp ent(?&), do: "&amp;"
  defp ent(?<), do: "&lt;"
  defp ent(?>), do: "&gt;"
  defp ent(?"), do: "&quot;"
  defp ent(?'), do: "&#39;"
end
