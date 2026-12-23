defmodule Corundum.Native.XML do
  @moduledoc """
  Native half of the Nokogiri shim (`shims/nokogiri.rb`).

  A document handle is `{:xdoc, %{ref, nodes, html}}`:

    * `nodes`: tuple indexed by node id (0 is the document node); each node is
      `{kind, name, attrs, children, parent, text}`. Ids are in document order
      until nodes are inserted (see `rank/1`).
    * `html`: whether it came from the HTML parser (affects serialization)
    * `ref`: the document's identity. A document is a shared, mutable resource
      as in Nokogiri: edits (`set_attr/4`, `insert/4`, ...) store the new node
      table in the process dictionary under the ref, so every Ruby wrapper of
      the document, and every node handle, sees them. Corundum values
      themselves stay immutable; only this native resource is shared.

  XML is parsed with OTP's `xmerl`; HTML with Corundum.Native.HTML; XPath
  (Corundum.Native.XPath) and CSS (Corundum.Native.CSS) run on the node table.

  A Ruby node is the pair (handle, id).
  """
  require Record
  import Kernel, except: [to_string: 1]

  for r <- [:xmlDocument, :xmlElement, :xmlText, :xmlAttribute, :xmlComment] do
    Record.defrecordp(r, Record.extract(r, from_lib: "xmerl/include/xmerl.hrl"))
  end

  alias Corundum.Native.{CSS, HTML}

  # --- parsing ---------------------------------------------------------------

  @doc """
  -> [:ok, handle, errors] | [:error, message]. Like libxml2's RECOVER mode
  (Nokogiri's default), a broken document is repaired instead of rejected and
  the error is reported in `errors`; strict mode returns the error.
  """
  def parse_xml(src, strict) when is_binary(src) do
    [{:sym, "ok"}, build(scan(src), false), []]
  catch
    :exit, reason ->
      msg = error_message(reason)

      if strict,
        do: [{:sym, "error"}, msg],
        else: [{:sym, "ok"}, build(scan(HTML.to_xhtml(src, :xml)), false), [msg]]
  end

  @doc """
  HTML goes through the tolerant parser (Corundum.Native.HTML), so it always
  parses; the node table is built from its tree directly.
  """
  def parse_html(src) when is_binary(src) do
    {doctype, comments, root} = HTML.parse_document(src)
    # the DTD is the document's first child, then comments before <html>, then the root
    st = %{nodes: %{1 => {:dtd, "html", [], [], 0, doctype}}, next: 2}
    {ids, st} = Enum.map_reduce(comments ++ [root], st, &from_tree(&1, 0, &2))
    nodes = Map.put(st.nodes, 0, {:document, nil, [], [1 | ids], nil, nil})
    nodes = List.to_tuple(for i <- 0..(st.next - 1), do: nodes[i])
    handle(nodes, true)
  end

  # A document is a shared resource (like Nokogiri's): the handle names it by a
  # ref and carries its node table as parsed. Edits store the new table in the
  # process dictionary under the ref; every wrapper of the document reads it
  # from there, so an edit through any node is seen by all of them.
  defp handle(nodes, html?), do: {:xdoc, %{ref: make_ref(), nodes: nodes, html: html?}}

  defp from_tree({:comment, t}, parent, st) do
    id = st.next
    {id, %{st | next: id + 1, nodes: Map.put(st.nodes, id, {:comment, "comment", [], [], parent, t})}}
  end

  defp from_tree({:text, t}, parent, st) do
    id = st.next
    {id, %{st | next: id + 1, nodes: Map.put(st.nodes, id, {:text, "text", [], [], parent, t})}}
  end

  defp from_tree({name, attrs, kids}, parent, st) do
    id = st.next
    {ids, st} = Enum.map_reduce(kids, %{st | next: id + 1}, &from_tree(&1, id, &2))
    {id, %{st | nodes: Map.put(st.nodes, id, {:element, name, attrs, ids, parent, nil})}}
  end

  defp scan(src) do
    {doc, _} = :xmerl_scan.string(:binary.bin_to_list(utf8_decl(src)), document: true, quiet: true, comments: true)
    doc
  end

  # Corundum strings are always UTF-8 (the shim converted any other encoding
  # already), so a declared encoding="Shift_JIS" must not make xmerl decode again
  defp utf8_decl("<?xml" <> _ = src) do
    case :binary.match(src, "?>") do
      {i, _} ->
        decl = binary_part(src, 0, i)
        decl = Regex.replace(~r/\sencoding\s*=\s*("[^"]*"|'[^']*')/, decl, "")
        decl <> binary_part(src, i, byte_size(src) - i)

      :nomatch ->
        src
    end
  end

  defp utf8_decl(src), do: src

  defp error_message({:fatal, {reason, _file, {:line, l}, {:col, c}}}), do: "#{l}:#{c}: #{inspect_reason(reason)}"
  defp error_message(other), do: inspect(other)

  defp inspect_reason({:error, r}), do: inspect_reason(r)
  defp inspect_reason(r) when is_atom(r), do: Atom.to_string(r)
  defp inspect_reason(r), do: inspect(r)

  defp build(doc, html?) do
    content = xmlDocument(doc, :content)
    st = %{nodes: %{}, next: 1}
    {ids, st} = Enum.map_reduce(group_texts(content), st, &add(&1, 0, &2))
    nodes = Map.put(st.nodes, 0, {:document, nil, [], Enum.reject(ids, &is_nil/1), nil, nil})
    nodes = List.to_tuple(for i <- 0..(st.next - 1), do: nodes[i])
    handle(nodes, html?)
  end

  # xmerl splits text at entity references (`a &amp; b` is three records);
  # adjacent text records become one text node, as in libxml2
  defp group_texts(content) do
    content
    |> Enum.chunk_by(&Record.is_record(&1, :xmlText))
    |> Enum.flat_map(fn
      [t | _] = texts when Record.is_record(t, :xmlText) -> [{:texts, texts}]
      other -> other
    end)
  end

  # Adds a record (and its subtree) -> {id | nil, state}. Records arrive in
  # document order, so ids are in document order too.
  defp add(rec, parent, st) when Record.is_record(rec, :xmlElement) do
    id = st.next
    attrs = for a <- xmlElement(rec, :attributes), do: {Atom.to_string(xmlAttribute(a, :name)), str(xmlAttribute(a, :value))}
    st = reserve(st, id)
    {kids, st} = Enum.map_reduce(group_texts(xmlElement(rec, :content)), st, &add(&1, id, &2))
    node = {:element, Atom.to_string(xmlElement(rec, :name)), attrs, Enum.reject(kids, &is_nil/1), parent, nil}
    {id, fill(st, id, node)}
  end

  defp add({:texts, recs}, parent, st) do
    id = st.next
    st = reserve(st, id)
    {id, fill(st, id, {:text, "text", [], [], parent, Enum.map_join(recs, &str(xmlText(&1, :value)))})}
  end

  defp add(rec, parent, st) when Record.is_record(rec, :xmlComment) do
    id = st.next
    st = reserve(st, id)
    {id, fill(st, id, {:comment, "comment", [], [], parent, str(xmlComment(rec, :value))})}
  end

  # processing instructions, DTD declarations: not part of the tree
  defp add(_rec, _parent, st), do: {nil, st}

  # ids are taken in document order before the subtree is built; the node is
  # stored once its children are known
  defp reserve(st, id), do: %{st | next: id + 1}
  defp fill(st, id, node), do: %{st | nodes: Map.put(st.nodes, id, node)}

  defp str(v) when is_list(v), do: List.to_string(v)
  defp str(v) when is_binary(v), do: v
  defp str(v) when is_atom(v), do: Atom.to_string(v)

  # --- navigation ------------------------------------------------------------

  defp node(h, id), do: elem(nodes(h), id)

  defp nodes({:xdoc, d}) do
    case Process.get({__MODULE__, d.ref}) do
      nil -> d.nodes
      st -> st.nodes
    end
  end

  def size(h), do: tuple_size(nodes(h))

  @doc """
  -> [:nodes, list] | [:value, scalar]. A node-set lists node ids, and
  attribute nodes as [name, value].
  """
  def xpath(h, id, expr, ns \\ nil) do
    bindings = if ns, do: ns_bindings(ns), else: default_bindings(h)

    case Corundum.Native.XPath.eval(h, id, expr, bindings) do
      nodes when is_list(nodes) ->
        [{:sym, "nodes"}, Enum.map(nodes, fn {:attr, el, name} -> [el, name]; n -> n end)]

      # Corundum floats are BEAM floats: no NaN or Infinity, so those are nil
      v when v in [:nan, :inf, :neg_inf] ->
        [{:sym, "value"}, nil]

      v ->
        [{:sym, "value"}, v]
    end
  end

  def kind(h, id), do: {:sym, Atom.to_string(elem(node(h, id), 0))}
  def name(h, id), do: elem(node(h, id), 1) || "document"
  def html?({:xdoc, d}), do: d.html

  def children(h, id), do: elem(node(h, id), 3)
  def element_children(h, id), do: Enum.filter(children(h, id), &(elem(node(h, &1), 0) == :element))
  def parent(h, id), do: elem(node(h, id), 4)

  def root(h, 0), do: Enum.find(children(h, 0), &(elem(node(h, &1), 0) == :element))

  def siblings(h, id) do
    case parent(h, id) do
      nil -> [id]
      p -> children(h, p)
    end
  end

  @doc "next/previous sibling; elements_only skips text and comments"
  def sibling(h, id, dir, elements_only) do
    sibs = siblings(h, id)
    sibs = if dir == {:sym, "previous"}, do: Enum.reverse(sibs), else: sibs

    sibs
    |> Enum.drop_while(&(&1 != id))
    |> Enum.drop(1)
    |> Enum.find(&(not elements_only or elem(node(h, &1), 0) == :element))
  end

  def ancestors(h, id) do
    case parent(h, id) do
      nil -> []
      p -> [p | ancestors(h, p)]
    end
  end

  @doc "All descendants in document order (the context node excluded)."
  def descendants(h, id), do: Enum.flat_map(children(h, id), &[&1 | descendants(h, &1)])

  def attr(h, id, name) do
    case List.keyfind(elem(node(h, id), 2), name, 0) do
      {_, v} -> v
      nil -> nil
    end
  end

  # namespace declarations aren't attributes in an XML document
  def attrs(h, id) do
    attrs = elem(node(h, id), 2)
    if html?(h), do: {:hash, attrs}, else: {:hash, Enum.reject(attrs, &xmlns_attr?/1)}
  end

  def local_name_of(h, id) do
    n = name(h, id)
    if html?(h) or elem(node(h, id), 0) != :element, do: n, else: local_name(n)
  end

  @doc "Text content: the node's own text, or all descendant text concatenated."
  def text(h, id) do
    case node(h, id) do
      {k, _, _, _, _, t} when k in [:text, :comment, :cdata] -> t
      {_, _, _, kids, _, _} -> kids |> Enum.reject(&(elem(node(h, &1), 0) in [:comment, :dtd])) |> Enum.map_join(&text(h, &1))
    end
  end

  # --- queries ---------------------------------------------------------------

  @doc "Elements under `id` matching a CSS selector, in document order."
  def css(h, id, selector) do
    sel = CSS.parse(selector)

    descendants(h, id)
    |> Enum.filter(&(elem(node(h, &1), 0) == :element and CSS.match?(sel, h, &1)))
  end

  @doc "Does element `id` match the selector (`node.matches?(sel)`)?"
  def matches(h, id, selector), do: elem(node(h, id), 0) == :element and CSS.match?(CSS.parse(selector), h, id)

  # used by CSS matching
  def element_info(h, id) do
    {_, name, attrs, _, _, _} = node(h, id)
    {name, attrs}
  end

  # --- editing ---------------------------------------------------------------
  #
  # Nokogiri's tree-editing API. Every function updates the shared document
  # (see the moduledoc) and returns something the shim needs (usually an id).

  @doc "An empty document (`Nokogiri::XML::Document.new`)"
  def new_document(html?), do: handle({{:document, nil, [], [], nil, nil}}, html?)

  @doc "A copy of the whole document (nodes and metadata) with its own identity"
  def copy_document({:xdoc, d} = h) do
    st = state(h)
    copy = {:xdoc, %{d | ref: make_ref(), nodes: st.nodes}}
    put_state(copy, st)
    Process.put({__MODULE__, :meta, elem(copy, 1).ref}, Process.get({__MODULE__, :meta, d.ref}, %{}))
    copy
  end

  # document-level values the shim keeps with the document (its Ruby class,
  # encoding, ...): they must be seen by every wrapper, like the nodes
  def meta({:xdoc, d}, key), do: Map.get(Process.get({__MODULE__, :meta, d.ref}, %{}), key)

  def set_meta({:xdoc, d}, key, value) do
    Process.put({__MODULE__, :meta, d.ref}, Map.put(Process.get({__MODULE__, :meta, d.ref}, %{}), key, value))
    value
  end

  defp state({:xdoc, d}), do: Process.get({__MODULE__, d.ref}) || %{nodes: d.nodes, ordered: true}
  # derived caches (document order, namespaces) are dropped on every edit
  defp put_state({:xdoc, d}, st), do: Process.put({__MODULE__, d.ref}, Map.drop(st, [:rank, :ns]))

  defp update(h, id, fun) do
    st = state(h)
    put_state(h, %{st | nodes: put_elem(st.nodes, id, fun.(elem(st.nodes, id)))})
  end

  # appends a node -> its id (new ids break document order)
  defp add_node(h, node) do
    st = state(h)
    id = tuple_size(st.nodes)
    put_state(h, %{st | nodes: Tuple.insert_at(st.nodes, id, node), ordered: false})
    id
  end

  def set_attr(h, id, name, value) do
    update(h, id, fn {k, n, attrs, kids, p, t} ->
      attrs = if List.keymember?(attrs, name, 0), do: List.keyreplace(attrs, name, 0, {name, value}), else: attrs ++ [{name, value}]
      {k, n, attrs, kids, p, t}
    end)

    value
  end

  def remove_attr(h, id, name) do
    old = attr(h, id, name)
    update(h, id, fn {k, n, attrs, kids, p, t} -> {k, n, List.keydelete(attrs, name, 0), kids, p, t} end)
    old
  end

  def set_name(h, id, name) do
    update(h, id, fn {k, _, attrs, kids, p, t} -> {k, name, attrs, kids, p, t} end)
    name
  end

  @doc "`content=`: a text/comment node's text, or an element's children replaced by one text node"
  def set_content(h, id, text) do
    case node(h, id) do
      {k, _, _, _, _, _} when k in [:text, :comment, :cdata] ->
        update(h, id, fn {k, n, a, kids, p, _} -> {k, n, a, kids, p, text} end)

      _ ->
        set_children(h, id, if(text == "", do: [], else: [create(h, {:sym, "text"}, text)]))
    end

    text
  end

  @doc "A detached node: element (name), text, comment or cdata (text), fragment"
  def create(h, {:sym, kind}, value) do
    case kind do
      "element" -> add_node(h, {:element, value, [], [], nil, nil})
      "text" -> add_node(h, {:text, "text", [], [], nil, value})
      "comment" -> add_node(h, {:comment, "comment", [], [], nil, value})
      "cdata" -> add_node(h, {:cdata, "#cdata-section", [], [], nil, value})
      "fragment" -> add_node(h, {:fragment, "#document-fragment", [], [], nil, nil})
    end
  end

  @doc "Detach a node from its parent (`unlink`/`remove`); it can be inserted again."
  def unlink(h, id) do
    case parent(h, id) do
      nil ->
        id

      p ->
        update(h, p, fn {k, n, a, kids, pp, t} -> {k, n, a, List.delete(kids, id), pp, t} end)
        update(h, id, fn {k, n, a, kids, _, t} -> {k, n, a, kids, nil, t} end)
        id
    end
  end

  @doc """
  Move `ids` (detached or not) to `where` relative to `target`:
  :append/:prepend (as its children) or :before/:after (as its siblings).
  A fragment's children are inserted in its place. Adjacent text nodes merge,
  as in libxml2. -> the ids now in the tree
  """
  def insert(h, ids, {:sym, where}, target) do
    ids = ids |> List.wrap() |> Enum.flat_map(&expand_fragment(h, &1))
    {parent, before} = insert_point(h, where, target)

    Enum.each(ids, fn id ->
      if id == parent or id in ancestors(h, parent),
        do: Corundum.RubyError.raise!("ArgumentError", "can't insert a node into itself or its descendant")

      unlink(h, id)
    end)

    kids = children(h, parent)
    at = if before == nil, do: length(kids), else: Enum.find_index(kids, &(&1 == before)) || length(kids)
    {pre, post} = Enum.split(kids, at)
    update(h, parent, fn {k, n, a, _, pp, t} -> {k, n, a, pre ++ ids ++ post, pp, t} end)
    Enum.each(ids, fn id -> update(h, id, fn {k, n, a, kids, _, t} -> {k, n, a, kids, parent, t} end) end)
    st = state(h)
    put_state(h, %{st | ordered: false})
    merge_texts(h, parent, ids)
  end

  defp insert_point(_h, "append", t), do: {t, nil}
  defp insert_point(h, "prepend", t), do: {t, List.first(children(h, t))}

  defp insert_point(h, "before", t), do: {parent!(h, t), t}

  defp insert_point(h, "after", t) do
    p = parent!(h, t)
    sibs = children(h, p)
    {p, Enum.at(sibs, Enum.find_index(sibs, &(&1 == t)) + 1)}
  end

  defp parent!(h, t) do
    parent(h, t) || Corundum.RubyError.raise!("RuntimeError", "Could not reparent node: no parent")
  end

  defp expand_fragment(h, id) do
    case node(h, id) do
      {:fragment, _, _, kids, _, _} -> kids
      _ -> [id]
    end
  end

  # libxml2 merges a text node into an adjacent text sibling when it's added;
  # the merged-away node is left detached -> inserted ids, merged ones mapped
  # to the node that absorbed them
  defp merge_texts(h, parent, inserted) do
    ins = MapSet.new(inserted)

    {kept, gone} =
      Enum.reduce(children(h, parent), {[], %{}}, fn id, {kept, gone} ->
        with [prev | _] <- kept,
             {:text, _, _, _, _, t} <- node(h, id),
             {:text, _, _, _, _, pt} <- node(h, prev),
             true <- MapSet.member?(ins, id) or MapSet.member?(ins, prev) do
          update(h, prev, fn {k, n, a, c, p, _} -> {k, n, a, c, p, pt <> t} end)
          update(h, id, fn {k, n, a, c, _, t} -> {k, n, a, c, nil, t} end)
          {kept, Map.put(gone, id, prev)}
        else
          _ -> {[id | kept], gone}
        end
      end)

    if gone != %{}, do: update(h, parent, fn {k, n, a, _, p, t} -> {k, n, a, Enum.reverse(kept), p, t} end)
    Enum.map(inserted, &Map.get(gone, &1, &1))
  end

  @doc "Replace an element's children (`children=`, `inner_html=`)"
  def set_children(h, id, new_ids) do
    Enum.each(children(h, id), &unlink(h, &1))
    insert(h, new_ids, {:sym, "append"}, id)
  end

  @doc "Copy a node (and its subtree if deep) from `src` into `h`, detached -> new id"
  def import(h, src, id, deep \\ true) do
    {k, n, a, kids, _, t} = node(src, id)
    new = add_node(h, {k, n, a, [], nil, t})

    if deep do
      copies = Enum.map(kids, &import(h, src, &1, true))
      update(h, new, fn {k, n, a, _, p, t} -> {k, n, a, copies, p, t} end)
      Enum.each(copies, fn c -> update(h, c, fn {k, n, a, kk, _, t} -> {k, n, a, kk, new, t} end) end)
    end

    new
  end

  @doc "Parse markup into detached nodes of `h` (fragment parsing) -> ids"
  def parse_fragment(h, markup) do
    mode = if html?(h), do: :html, else: :xml
    Enum.map(HTML.parse_fragment(markup, mode), &from_tree_into(h, &1))
  end

  defp from_tree_into(h, {:text, t}), do: add_node(h, {:text, "text", [], [], nil, t})
  defp from_tree_into(h, {:comment, t}), do: add_node(h, {:comment, "comment", [], [], nil, t})

  defp from_tree_into(h, {name, attrs, kids}) do
    id = add_node(h, {:element, name, attrs, [], nil, nil})
    ids = Enum.map(kids, &from_tree_into(h, &1))
    update(h, id, fn {k, n, a, _, p, t} -> {k, n, a, ids, p, t} end)
    Enum.each(ids, fn c -> update(h, c, fn {k, n, a, kk, _, t} -> {k, n, a, kk, id, t} end) end)
    id
  end

  @doc "`Node#path`: /r/b[2]/text() style XPath to the node"
  def path(_h, 0), do: "/"

  def path(h, id) do
    case parent(h, id) do
      nil -> "?"
      p ->
        {kind, name, _, _, _, _} = node(h, id)
        # an element in a default namespace can't be named without a prefix: libxml2 writes `*`
        star? = kind == :element and not String.contains?(name, ":") and namespace(h, id) != nil
        step = case kind, do: (:element -> if(star?, do: "*", else: name); :text -> "text()"; :comment -> "comment()"; _ -> "node()")
        same = Enum.filter(children(h, p), fn s -> {k, n, _, _, _, _} = node(h, s); k == kind and (kind != :element or star? or n == name) end)
        step = if length(same) > 1, do: "#{step}[#{Enum.find_index(same, &(&1 == id)) + 1}]", else: step
        if p == 0, do: "/" <> step, else: path(h, p) <> "/" <> step
    end
  end

  # --- namespaces ----------------------------------------------------------------
  # Names are stored as written (`dc:creator`) and `xmlns`/`xmlns:p` declarations
  # stay attributes, so serialization needs nothing; the namespace of each element
  # is derived (and cached per document version).

  defp xmlns_attr?({"xmlns", _}), do: true
  defp xmlns_attr?({"xmlns:" <> _, _}), do: true
  defp xmlns_attr?(_), do: false

  def split_qname(name) do
    case :binary.split(name, ":") do
      [p, l] -> {p, l}
      [l] -> {nil, l}
    end
  end

  def local_name(name), do: elem(split_qname(name), 1)

  @doc "element id -> namespace href (nil: none), or nil when the document declares no namespaces"
  def ns_index(h) do
    st = state(h)

    case st do
      %{ns: idx} ->
        idx

      _ ->
        idx = if html?(h), do: nil, else: build_ns_index(h)
        {:xdoc, d} = h
        Process.put({__MODULE__, d.ref}, Map.put(st, :ns, idx))
        idx
    end
  end

  defp build_ns_index(h) do
    nodes = nodes(h)

    declares? =
      Enum.any?(0..(tuple_size(nodes) - 1)//1, fn i ->
        match?({:element, _, attrs, _, _, _} when attrs != [], elem(nodes, i)) and
          Enum.any?(elem(elem(nodes, i), 2), &xmlns_attr?/1)
      end)

    if declares?, do: ns_walk(h, 0, %{}, %{}), else: nil
  end

  defp ns_walk(h, id, scope, acc) do
    case node(h, id) do
      {:element, name, attrs, kids, _, _} ->
        scope = Enum.reduce(attrs, scope, fn
          {"xmlns", v}, sc -> Map.put(sc, nil, v)
          {"xmlns:" <> p, v}, sc -> Map.put(sc, p, v)
          _, sc -> sc
        end)

        {prefix, _} = split_qname(name)
        acc = Map.put(acc, id, Map.get(scope, prefix))
        acc = Map.put(acc, {:scope, id}, scope)
        Enum.reduce(kids, acc, &ns_walk(h, &1, scope, &2))

      {_, _, _, kids, _, _} ->
        Enum.reduce(kids, acc, &ns_walk(h, &1, scope, &2))
    end
  end

  @doc "[prefix, href] of an element's namespace, or nil"
  def namespace(h, id) do
    with idx when idx != nil <- ns_index(h),
         href when href != nil <- Map.get(idx, id) do
      [elem(split_qname(name(h, id)), 0), href]
    else
      _ -> nil
    end
  end

  @doc "In-scope namespaces as Nokogiri's hash: {\"xmlns:p\" => href}, own declarations first"
  def namespaces(h, id) do
    case ns_index(h) do
      nil ->
        {:hash, []}

      idx ->
        own = for {k, v} = a <- elem(node(h, id), 2), xmlns_attr?(a), do: {k, v}
        scope = Map.get(idx, {:scope, id}, %{})
        inherited = for {p, v} <- scope, key = if(p, do: "xmlns:" <> p, else: "xmlns"), not List.keymember?(own, key, 0), do: {key, v}
        {:hash, own ++ order_like_root(h, inherited)}
    end
  end

  # inherited declarations in the order they were written, outermost last
  defp order_like_root(h, pairs) do
    decl_order =
      h
      |> preorder()
      |> Enum.flat_map(fn i -> case node(h, i), do: ({:element, _, a, _, _, _} -> for(x <- a, xmlns_attr?(x), do: elem(x, 0)); _ -> []) end)

    Enum.sort_by(pairs, fn {k, _} -> Enum.find_index(decl_order, &(&1 == k)) || 0 end)
  end

  @doc "An element's own namespace declarations: [[prefix, href], ...]"
  def namespace_definitions(h, id) do
    for {k, v} = a <- elem(node(h, id), 2), xmlns_attr?(a) do
      case k do
        "xmlns" -> [nil, v]
        "xmlns:" <> p -> [p, v]
      end
    end
  end

  # XPath prefix bindings when none are given: the root element's in-scope
  # namespaces, the default one under the prefix "xmlns" (as Nokogiri does)
  defp default_bindings(h) do
    root = Enum.find(children(h, 0), &(elem(node(h, &1), 0) == :element))
    if root == nil or ns_index(h) == nil, do: %{}, else: ns_bindings(namespaces(h, root))
  end

  defp ns_bindings({:mhash, _, _} = h), do: ns_bindings(Corundum.Values.hn(h))

  defp ns_bindings({:hash, pairs}) do
    Map.new(pairs, fn {k, v} ->
      k = if is_tuple(k), do: elem(k, 1), else: k

      case k do
        "xmlns" -> {"xmlns", v}
        "xmlns:" <> p -> {p, v}
        p -> {p, v}
      end
    end)
  end

  defp ns_bindings(_), do: %{}

  @doc "remove_namespaces!: every element and attribute gets its local name; declarations go"
  def remove_namespaces(h) do
    st = state(h)

    nodes =
      Enum.reduce(0..(tuple_size(st.nodes) - 1)//1, st.nodes, fn i, nodes ->
        case elem(nodes, i) do
          {:element, name, attrs, kids, p, t} ->
            attrs = for {k, v} = a <- attrs, not xmlns_attr?(a), do: {local_name(k), v}
            put_elem(nodes, i, {:element, local_name(name), attrs, kids, p, t})

          _ ->
            nodes
        end
      end)

    put_state(h, %{st | nodes: nodes})
    nil
  end

  @doc "nil while ids are in document order, else id -> position (cached until the next edit)"
  def rank(h) do
    st = state(h)

    cond do
      st.ordered -> nil
      Map.has_key?(st, :rank) -> st.rank
      true ->
        r = h |> preorder() |> Enum.with_index() |> Map.new()
        {:xdoc, d} = h
        Process.put({__MODULE__, d.ref}, Map.put(st, :rank, r))
        r
    end
  end

  @doc "All nodes in the document tree, in document order"
  def preorder(h), do: [0 | descendants(h, 0)]

  # --- serialization -----------------------------------------------------------

  @void ~w(area base br col embed hr img input link meta param source track wbr)

  # HTML4 elements libxml2 knows as non-inline: its serializer puts newlines
  # around them (unknown elements, e.g. <nav>, get none)
  @html_block ~w(address area base blockquote body caption center col colgroup dd dir div dl dt fieldset form frame frameset
                 h1 h2 h3 h4 h5 h6 head hr html isindex legend li link menu meta noframes noscript ol optgroup option p param
                 pre style table tbody td tfoot th thead title tr ul)

  @doc "libxml2-style output: an element whose children are all elements gets them indented."
  def to_xml(h, id), do: IO.iodata_to_binary(ser(h, id, html?(h), 0))
  def inner_xml(h, id) do
    html? = html?(h)
    kids = children(h, id)
    body = if html?, do: html_kids(h, kids, elem(node(h, id), 1) || ""), else: Enum.map(kids, &ser(h, &1, false, 0))
    IO.iodata_to_binary(body)
  end

  # libxml2's htmlNodeDumpFormatOutput: a newline after a non-inline element
  # followed by a non-text sibling, unless the parent's name starts with "p"
  defp html_kids(h, kids, parent_name) do
    p_parent = String.starts_with?(parent_name, "p")

    kids
    |> Enum.chunk_every(2, 1)
    |> Enum.map(fn
      [k, nxt] ->
        nl = not p_parent and html_block?(h, k) and elem(node(h, nxt), 0) != :text
        [ser(h, k, true, 0), if(nl, do: "\n", else: [])]

      [k] ->
        ser(h, k, true, 0)
    end)
  end

  defp html_block?(h, id), do: match?({:element, n, _, _, _, _} when n in @html_block, node(h, id))

  @doc """
  An HTML document as libxml2 saves it: the DOCTYPE on its own line, the
  children, a final newline, and a Content-Type <meta> added to <head> when it
  has none (on a copy: the document itself isn't changed).
  """
  def html_document(h) do
    h = with_meta_charset(h)

    body =
      Enum.map(children(h, 0), fn id ->
        case node(h, id) do
          {:dtd, _, _, _, _, _} -> [ser(h, id, true, 0), "\n"]
          _ -> ser(h, id, true, 0)
        end
      end)

    IO.iodata_to_binary([body, "\n"])
  end

  defp with_meta_charset(h) do
    head =
      Enum.find_value(children(h, 0), fn id ->
        if name(h, id) == "html", do: Enum.find(element_children(h, id), &(name(h, &1) == "head"))
      end)

    has_meta? =
      head != nil and
        Enum.any?(element_children(h, head), fn m ->
          name(h, m) == "meta" and
            (attr(h, m, "charset") != nil or String.downcase(attr(h, m, "http-equiv") || "") == "content-type")
        end)

    if head == nil or has_meta? do
      h
    else
      nodes = nodes(h)
      id = tuple_size(nodes)
      charset = meta(h, "encoding") || "UTF-8"
      meta_node = {:element, "meta", [{"http-equiv", "Content-Type"}, {"content", "text/html; charset=#{charset}"}], [], head, nil}
      {k, n, a, kids, p, t} = elem(nodes, head)
      nodes = nodes |> put_elem(head, {k, n, a, [id | kids], p, t}) |> Tuple.insert_at(id, meta_node)
      {:xdoc, %{ref: make_ref(), nodes: nodes, html: true}}
    end
  end

  def document_xml(h) do
    body = Enum.map(children(h, 0), &[ser(h, &1, false, 0), "\n"])
    IO.iodata_to_binary(["<?xml version=\"1.0\"?>\n", body])
  end

  defp ser(h, id, html?, level) do
    case node(h, id) do
      {k, _, _, kids, _, _} when k in [:document, :fragment] ->
        if html?, do: html_kids(h, kids, ""), else: Enum.map(kids, &ser(h, &1, html?, level))

      {:cdata, _, _, _, _, t} ->
        ["<![CDATA[", t, "]]>"]

      {:dtd, _, _, _, _, t} ->
        ["<!", t, ">"]

      {:text, _, _, _, _, t} ->
        esc(t)

      {:comment, _, _, _, _, t} ->
        ["<!--", t, "-->"]

      {:element, name, attrs, kids, _, _} ->
        open = ["<", name, Enum.map(attrs, fn {k, v} -> [" ", k, "=\"", esc_attr(v), "\""] end)]

        cond do
          html? and name in @void -> [open, ">"]
          kids == [] and not html? -> [open, "/>"]
          html? and name in ~w(script style) -> [open, ">", Enum.map(kids, &text(h, &1)), "</", name, ">"]
          html? and kids == [] -> [open, "></", name, ">"]

          html? ->
            multi = name in @html_block and length(kids) > 1 and not String.starts_with?(name, "p")
            first_nl = multi and elem(node(h, hd(kids)), 0) != :text
            last_nl = multi and elem(node(h, List.last(kids)), 0) != :text
            [open, ">", if(first_nl, do: "\n", else: []), html_kids(h, kids, name), if(last_nl, do: "\n", else: []), "</", name, ">"]

          not html? and Enum.all?(kids, &(elem(node(h, &1), 0) != :text)) ->
            pad = String.duplicate("  ", level)
            inner = Enum.map(kids, &["\n", pad, "  ", ser(h, &1, html?, level + 1)])
            [open, ">", inner, "\n", pad, "</", name, ">"]
          true -> [open, ">", Enum.map(kids, &ser(h, &1, html?, level + 1)), "</", name, ">"]
        end
    end
  end

  def esc(t), do: t |> String.replace("&", "&amp;") |> String.replace("<", "&lt;") |> String.replace(">", "&gt;")
  def esc_attr(t), do: t |> esc() |> String.replace("\"", "&quot;")
end
