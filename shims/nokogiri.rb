# Nokogiri for Corundum: the gem's Ruby API over a native (Elixir/OTP) document
# instead of libxml2. See lib/corundum/native/xml.ex.
#
# A node is (document handle, id). As in Nokogiri, a document is a shared,
# mutable resource: an edit through any node (`a["rel"] = "x"`, `remove`,
# `add_child`) is seen through every other node and the document. The node
# objects themselves are plain Corundum values; only the document is shared.

module Nokogiri
  VERSION = "1.18.0-corundum"

  class SyntaxError < StandardError; end

  def self.XML(src, url = nil, encoding = nil, options = nil, &blk) = XML::Document.parse(src, url, encoding, options, &blk)
  def self.HTML(src, url = nil, encoding = nil, options = nil) = HTML4::Document.parse(src, url, encoding)
  def self.HTML4(src, url = nil, encoding = nil, options = nil) = HTML4::Document.parse(src, url, encoding)
  def self.HTML5(src, url = nil, encoding = nil, options = nil) = HTML4::Document.parse(src, url, encoding)

  # No HTML5 (gumbo) parser: HTML5 entry points use the HTML4 parser.
  def self.uses_gumbo? = false
  def self.jruby? = false
  def self.uses_libxml? = false

  # Strings are UTF-8 only: input in another encoding is converted once, here,
  # and everything after works on UTF-8 (a declared encoding in the document is ignored).
  def self.utf8(src, encoding)
    src = src.to_s
    encoding.nil? ? src : src.encode("UTF-8", encoding)
  end
  def self.parse(src) = src.lstrip.downcase.start_with?("<!doctype html", "<html") ? HTML(src) : XML(src)

  module CSS
    class SyntaxError < Nokogiri::SyntaxError; end
  end

  # Corundum's native document emulates libxml2's behaviour and output, so gems'
  # libxml2 code paths (e.g. Loofah's escaping workarounds) apply.
  class VersionInfo
    def self.instance = new
    def libxml2? = true
    def libxml2_using_packaged? = true
    def libxml2_using_system? = false
    def libxslt? = false
    def jruby? = false
    def windows? = false
    def engine = "corundum"
    def loaded_libxml_version = "2.13.9"
    def compiled_libxml_version = "2.13.9"
    def to_hash = { "nokogiri" => { "version" => Nokogiri::VERSION } }
  end

  module XML
    class SyntaxError < Nokogiri::SyntaxError; end

    # Parse options (libxml2 bit values). The config block's result is used:
    # `Nokogiri::XML(src) { |config| config.strict }`.
    class ParseOptions
      STRICT = 0
      RECOVER = 1
      NOENT = 2
      NOBLANKS = 256
      NONET = 2048
      DEFAULT_XML = RECOVER | NONET
      DEFAULT_HTML = RECOVER | NONET

      attr_reader :options

      def initialize(options = DEFAULT_XML) = (@options = options)

      def strict = (@options = @options - (@options & RECOVER); self)
      def recover = (@options = @options | RECOVER; self)
      def noblanks = (@options = @options | NOBLANKS; self)
      def nonet = (@options = @options | NONET; self)
      def noent = (@options = @options | NOENT; self)
      def strict? = (@options & RECOVER) == 0
      def recover? = !strict?
      def to_i = @options
    end

    module XPath
      class SyntaxError < Nokogiri::XML::SyntaxError; end
    end

    class Node
      class SaveOptions
        FORMAT = 1
        NO_DECLARATION = 2
        NO_EMPTY_TAGS = 4
        NO_XHTML = 8
        AS_XHTML = 16
        AS_XML = 32
        AS_HTML = 64
        AS_BUILDER = 128
        DEFAULT_XML = FORMAT | AS_XML
        DEFAULT_HTML = FORMAT | NO_DECLARATION | NO_EMPTY_TAGS | AS_HTML
        DEFAULT_XHTML = FORMAT | NO_DECLARATION | NO_EMPTY_TAGS | AS_XHTML
      end

      ELEMENT_NODE = 1
      ATTRIBUTE_NODE = 2
      TEXT_NODE = 3
      CDATA_SECTION_NODE = 4
      COMMENT_NODE = 8
      DOCUMENT_NODE = 9
      DOCUMENT_FRAG_NODE = 11
      HTML_DOCUMENT_NODE = 13

      # Node.new(handle, id) wraps a node; Node.new("name", document) creates an element
      def initialize(a, b)
        if b.is_a?(Integer)
          @handle = a
          @id = b
        else
          @handle = b.handle
          @id = __native__(:XML, :create, @handle, :element, a.to_s)
        end
      end

      def handle = @handle
      def node_id = @id

      def self.wrap(handle, id)
        case __native__(:XML, :kind, handle, id)
        when :element then Element.new(handle, id)
        when :text then Text.new(handle, id)
        when :comment then Comment.new(handle, id)
        when :cdata then CDATA.new(handle, id)
        when :dtd then DTD.new(handle, id)
        when :fragment
          __native__(:XML, :html?, handle) ? Nokogiri::HTML4::DocumentFragment.new(handle, id) : DocumentFragment.new(handle, id)
        else
          cls = __native__(:XML, :meta, handle, "class")
          if cls
            Object.const_get(cls).new(handle, id)
          elsif __native__(:XML, :html?, handle)
            Nokogiri::HTML4::Document.new(handle, id)
          else
            Document.new(handle, id)
          end
        end
      end

      def ==(other) = other.is_a?(Node) && other.node_id == @id && other.handle == @handle
      def eql?(other) = self == other
      def hash = @id.hash

      def type
        case __native__(:XML, :kind, @handle, @id)
        when :element then ELEMENT_NODE
        when :text then TEXT_NODE
        when :cdata then CDATA_SECTION_NODE
        when :comment then COMMENT_NODE
        when :fragment then DOCUMENT_FRAG_NODE
        else __native__(:XML, :html?, @handle) ? HTML_DOCUMENT_NODE : DOCUMENT_NODE
        end
      end

      def node_type = type

      def wrap_all(ids) = NodeSet.new(ids.map { |i| Node.wrap(@handle, i) })

      # the local name (`creator` for `<dc:creator>`); HTML names are as written
      def name = __native__(:XML, :local_name_of, @handle, @id)
      def node_name = name

      def text = __native__(:XML, :text, @handle, @id)
      def content = text
      def inner_text = text
      def to_str = text

      def [](key) = __native__(:XML, :attr, @handle, @id, key.to_s)
      def attr(key) = self[key]
      def get_attribute(key) = self[key]
      def key?(key) = !self[key].nil?
      def has_attribute?(key) = key?(key)

      def attribute_pairs = __native__(:XML, :attrs, @handle, @id)
      def attributes = attribute_nodes.map { |a| [a.name, a] }.to_h
      def attribute(key) = self[key].nil? ? nil : Attr.new(@handle, @id, key.to_s)
      def attribute_nodes = attribute_pairs.map { |k, _| Attr.new(@handle, @id, k) }
      def keys = attribute_nodes.map(&:name)
      def values = attribute_pairs.values
      def each(&blk) = attribute_pairs.each(&blk)

      def children = wrap_all(__native__(:XML, :children, @handle, @id))
      def element_children = wrap_all(__native__(:XML, :element_children, @handle, @id))
      def elements = element_children
      def child = children.first
      def first_element_child = element_children.first
      def last_element_child = element_children.last

      def parent
        p = __native__(:XML, :parent, @handle, @id)
        p.nil? ? nil : Node.wrap(@handle, p)
      end

      def ancestors = wrap_all(__native__(:XML, :ancestors, @handle, @id))
      def document = Node.wrap(@handle, 0)
      def path = __native__(:XML, :path, @handle, @id)

      # children first, then the node itself (as Nokogiri)
      def traverse(&blk)
        children.each { |c| c.traverse(&blk) }
        blk.call(self)
        self
      end

      def next_sibling = sibling(:next, false)
      def previous_sibling = sibling(:previous, false)
      def next_element = sibling(:next, true)
      def previous_element = sibling(:previous, true)
      def next = next_sibling
      def previous = previous_sibling

      def sibling(dir, elements_only)
        s = __native__(:XML, :sibling, @handle, @id, dir, elements_only)
        s.nil? ? nil : Node.wrap(@handle, s)
      end

      def element? = false
      def elem? = element?
      def text? = false
      def comment? = false
      def cdata? = false
      def document? = false
      def fragment? = false
      def html? = false
      def blank? = text.strip.empty?

      # --- editing (the document is shared: every node sees these) ---

      def []=(key, value)
        __native__(:XML, :set_attr, @handle, @id, key.to_s, value.to_s)
      end

      def set_attribute(key, value) = (self[key] = value)

      def remove_attribute(key)
        __native__(:XML, :remove_attr, @handle, @id, key.to_s)
      end

      def delete(key) = remove_attribute(key)

      def name=(n)
        __native__(:XML, :set_name, @handle, @id, n.to_s)
      end

      def node_name=(n)
        self.name = n
      end

      def content=(s)
        __native__(:XML, :set_content, @handle, @id, s.to_s)
      end

      def native_content=(s)
        self.content = s
      end

      def inner_html=(markup)
        __native__(:XML, :set_children, @handle, @id, __native__(:XML, :parse_fragment, @handle, markup.to_s))
      end

      def children=(x)
        __native__(:XML, :set_children, @handle, @id, node_ids(x))
      end

      def add_child(x) = insert(x, :append, @id)
      def prepend_child(x) = insert(x, :prepend, @id)
      def add_next_sibling(x) = insert(x, :after, @id)
      def add_previous_sibling(x) = insert(x, :before, @id)

      def <<(x)
        add_child(x)
        self
      end

      def after(x)
        add_next_sibling(x)
        self
      end

      def before(x)
        add_previous_sibling(x)
        self
      end

      def next=(x)
        add_next_sibling(x)
      end

      def previous=(x)
        add_previous_sibling(x)
      end

      def replace(x)
        r = add_previous_sibling(x)
        unlink
        r
      end

      def swap(x)
        replace(x)
        self
      end

      def unlink
        __native__(:XML, :unlink, @handle, @id)
        self
      end

      def remove = unlink

      def wrap(x)
        outer = x.is_a?(String) ? parse_markup(x).find(&:element?) : x
        add_previous_sibling(outer)
        outer.add_child(self)
        self
      end

      def classes = (self["class"] || "").split
      def add_class(names) = set_classes(classes | names.to_s.split)
      def append_class(names) = set_classes(classes + names.to_s.split)

      def remove_class(names = nil)
        rest = names.nil? ? [] : classes - names.to_s.split
        if rest.empty?
          remove_attribute("class")
        else
          self["class"] = rest.join(" ")
        end
        self
      end

      # a deep copy: a new document (of the same class) with its own nodes
      def dup(level = 1) = self.class.new(__native__(:XML, :copy_document, @handle), 0).class.new(@handle, __native__(:XML, :import, @handle, @handle, @id, level != 0))
      def clone(level = 1) = dup(level)

      def fragment(tags) = document.fragment(tags)

      def parse(markup) = parse_markup(markup)

      # libxml2's xmlEncodeSpecialChars
      def encode_special_chars(s) = s.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;").gsub("\r", "&#13;")

      # --- namespaces (derived from the xmlns declarations in the document) ---

      def namespace
        prefix, href = __native__(:XML, :namespace, @handle, @id)
        href.nil? ? nil : Namespace.new(prefix, href, document)
      end

      def namespaces = __native__(:XML, :namespaces, @handle, @id)

      def namespace_definitions
        __native__(:XML, :namespace_definitions, @handle, @id).map { |prefix, href| Namespace.new(prefix, href, document) }
      end

      def namespace_scopes = namespaces.map { |k, v| Namespace.new(k == "xmlns" ? nil : k.delete_prefix("xmlns:"), v, document) }

      def add_namespace_definition(prefix, href)
        set_attribute(prefix.nil? ? "xmlns" : "xmlns:#{prefix}", href)
        Namespace.new(prefix, href, document)
      end

      def add_namespace(prefix, href) = add_namespace_definition(prefix, href)

      private

      def set_classes(list)
        self["class"] = list.join(" ")
        self
      end

      # String: markup parsed in this document; Node / NodeSet: as they are
      def node_ids(x)
        if x.is_a?(String)
          __native__(:XML, :parse_fragment, @handle, x)
        elsif x.is_a?(NodeSet)
          x.to_a.map { |n| own(n) }
        else
          [own(x)]
        end
      end

      # a node from another document is copied into this one
      def own(n) = n.handle == @handle ? n.node_id : __native__(:XML, :import, @handle, n.handle, n.node_id, true)

      def insert(x, where, target)
        ids = __native__(:XML, :insert, @handle, node_ids(x), where, target)
        nodes = ids.map { |i| Node.wrap(@handle, i) }
        x.is_a?(Node) && !x.is_a?(DocumentFragment) ? nodes.first : NodeSet.new(nodes)
      end

      def parse_markup(markup) = NodeSet.new(__native__(:XML, :parse_fragment, @handle, markup).map { |i| Node.wrap(@handle, i) })

      public

      # trailing hashes: namespace bindings (prefix => href), then variables
      def xpath(*args)
        exprs = args.reject { |a| a.is_a?(Hash) }
        ns = args.find { |a| a.is_a?(Hash) }
        found = []
        exprs.each do |expr|
          kind, v = __native__(:XML, :xpath, @handle, @id, expr, ns)
          return v if kind == :value
          found.concat(v)
        end
        NodeSet.new(found.uniq.map { |n| n.is_a?(Integer) ? Node.wrap(@handle, n) : Attr.new(@handle, n[0], n[1]) })
      end

      def at_xpath(*args)
        r = xpath(*args)
        r.is_a?(NodeSet) ? r.first : r
      end

      # namespace hashes are accepted; `ns|tag` matches the element written `ns:tag`
      def css(*selectors) = wrap_all(selectors.reject { |s| s.is_a?(Hash) }.flat_map { |s| __native__(:XML, :css, @handle, @id, s) }.uniq.sort)
      def at_css(*selectors) = css(*selectors).first

      def search(*paths) = paths.map { |s| xpath?(s) ? xpath(s) : css(s) }.reduce { |a, b| a + b }
      def at(path) = search(path).first

      def xpath?(s) = s.start_with?("/", "./", "../", "(") || s == "." || s == ".."

      def matches?(selector) = __native__(:XML, :matches, @handle, @id, selector)

      def to_s = to_xml
      def to_xml = __native__(:XML, :to_xml, @handle, @id)
      # an HTML document's nodes are written as HTML, unformatted, whatever's asked
      def to_html(options = {})
        with = options[:save_with]
        if with && with & SaveOptions::AS_HTML == 0
          raise NotImplementedError, "to_html(save_with: #{with}): only SaveOptions with AS_HTML are supported by Corundum's nokogiri"
        end
        to_xml
      end
      def outer_html = to_xml
      def inner_html = __native__(:XML, :inner_xml, @handle, @id)

      def inspect = "#<#{self.class} #{name}>"
    end

    class Element < Node
      def element? = true

      def inspect
        attrs = attribute_pairs.map { |k, v| " #{k}=#{v.inspect}" }.join
        "#<#{self.class} <#{name}#{attrs}>>"
      end
    end

    class Text < Node
      # Text.new(handle, id) wraps; Text.new("string", document) creates
      def initialize(a, b)
        if b.is_a?(Integer)
          @handle = a
          @id = b
        else
          @handle = b.handle
          @id = __native__(:XML, :create, @handle, :text, a.to_s)
        end
      end

      def text? = true
      def name = "text"
      def inspect = "#<#{self.class} #{text.inspect}>"
    end

    class CDATA < Text
      def initialize(a, b)
        if b.is_a?(Integer)
          @handle = a
          @id = b
        else
          @handle = a.handle
          @id = __native__(:XML, :create, @handle, :cdata, b.to_s)
        end
      end

      def cdata? = true
      def text? = false
      def name = "#cdata-section"
    end

    class Comment < Node
      # Comment.new(handle, id) wraps; Comment.new(document, "string") creates
      def initialize(a, b)
        if b.is_a?(Integer)
          @handle = a
          @id = b
        else
          @handle = a.handle
          @id = __native__(:XML, :create, @handle, :comment, b.to_s)
        end
      end

      def comment? = true
      def name = "comment"
      def inspect = "#<#{self.class} #{text.inspect}>"
    end

    class Namespace
      attr_reader :prefix, :href, :document

      def initialize(prefix, href, document = nil)
        @prefix = prefix
        @href = href
        @document = document
      end

      def ==(other) = other.is_a?(Namespace) && other.prefix == @prefix && other.href == @href
      def inspect = "#<Nokogiri::XML::Namespace prefix=#{@prefix.inspect} href=#{@href.inspect}>"
    end

    # <!DOCTYPE ...> (libxml2 keeps one on every HTML document)
    class DTD < Node
      def name = "html"
      def to_s = to_html
      def inspect = "#<#{self.class} #{to_html}>"
    end

    class DocumentFragment < Node
      def self.parse(tags, *_rest) = new(XML::Document.new, tags)

      # DocumentFragment.new(handle, id) wraps; .new(document, tags = nil) creates
      def initialize(a, b = nil, *_ctx)
        if b.is_a?(Integer)
          @handle = a
          @id = b
        else
          @handle = a.handle
          @id = __native__(:XML, :create, @handle, :fragment, nil)
          __native__(:XML, :insert, @handle, __native__(:XML, :parse_fragment, @handle, b.to_s), :append, @id) unless b.nil?
        end
      end

      def fragment? = true
      def name = "#document-fragment"
      def to_s = to_html
      # each child serialized on its own (no formatting newlines between them)
      def to_html(options = {}) = children.map { |c| c.to_html(options) }.join
      def to_xml = children.map(&:to_xml).join
      def serialize = to_html
      def inspect = "#<#{self.class} #{children.inspect}>"
    end

    # An attribute of an element: reads and writes go to the element (live)
    class Attr < Node
      def initialize(handle, element, name)
        @handle = handle
        @id = element
        @name = name
      end

      def name = @name.include?(":") ? @name.split(":", 2).last : @name
      def node_name = name

      def namespace
        prefix = @name.include?(":") ? @name.split(":", 2).first : nil
        return nil if prefix.nil?
        href = parent.namespaces["xmlns:#{prefix}"]
        href && Namespace.new(prefix, href, document)
      end

      def value = __native__(:XML, :attr, @handle, @id, @name)
      def text = value
      def content = value
      def to_s = value.to_s
      def to_str = value.to_s

      def value=(v)
        __native__(:XML, :set_attr, @handle, @id, @name, v.to_s)
      end

      def content=(v)
        self.value = v
      end

      def parent = Node.wrap(@handle, @id)
      def element = parent
      def type = ATTRIBUTE_NODE
      def element? = false

      def remove
        __native__(:XML, :remove_attr, @handle, @id, @name)
        self
      end

      def unlink = remove
      def ==(other) = other.is_a?(Attr) && other.node_id == @id && other.name == @name && other.handle == @handle
      def inspect = "#<Nokogiri::XML::Attr name=#{@name.inspect} value=#{value.inspect}>"
    end

    class Document < Node
      def self.parse(src, url = nil, encoding = nil, options = nil)
        opts = options.is_a?(ParseOptions) ? options : ParseOptions.new(options || ParseOptions::DEFAULT_XML)
        if block_given?
          r = yield(opts)
          opts = r if r.is_a?(ParseOptions)
        end
        status, v, errs = __native__(:XML, :parse_xml, Nokogiri.utf8(src, encoding), opts.strict?)
        raise Nokogiri::XML::SyntaxError, v if status == :error
        new(v, 0, errs.map { |m| Nokogiri::XML::SyntaxError.new(m) })
      end

      # Document.new wraps (handle, 0); with no handle it's a new empty document
      def initialize(handle = nil, id = 0, errors = [])
        @handle = handle.nil? || handle.is_a?(String) ? __native__(:XML, :new_document, html_document?) : handle
        @id = 0
        @errors = errors
        __native__(:XML, :set_meta, @handle, "class", self.class.name)
      end

      def html_document? = false

      attr_reader :errors

      def root
        r = __native__(:XML, :root, @handle, 0)
        r.nil? ? nil : Node.wrap(@handle, r)
      end

      def namespaces = root.nil? ? {} : root.namespaces

      def remove_namespaces!
        __native__(:XML, :remove_namespaces, @handle)
        self
      end

      def root=(node)
        old = root
        if old.nil?
          add_child(node)
        else
          old.replace(node)
        end
      end

      def encoding = __native__(:XML, :meta, @handle, "encoding")

      def encoding=(e)
        __native__(:XML, :set_meta, @handle, "encoding", e)
      end

      def create_element(name, *contents)
        el = Element.new(name.to_s, self)
        contents.each do |c|
          if c.is_a?(Hash)
            c.each { |k, v| el[k.to_s] = v.to_s }
          else
            el.content = c.to_s
          end
        end
        yield el if block_given?
        el
      end

      # Nokogiri extends nodes with these modules as it hands them out; Corundum
      # objects have no singleton classes, so they are only recorded (gems that
      # rely on them include the modules into the node classes instead).
      def decorators(key) = []
      def decorate(node) = node

      def create_text_node(s) = Text.new(s.to_s, self)
      def create_comment(s) = Comment.new(self, s.to_s)
      def create_cdata(s) = CDATA.new(self, s.to_s)
      def fragment(tags = nil) = DocumentFragment.new(self, tags)
      # a deep copy: a new document (of the same class) with its own nodes
      def dup(level = 1) = self.class.new(__native__(:XML, :copy_document, @handle), 0)

      def to_xml = __native__(:XML, :document_xml, @handle)
      def to_s = to_xml
      def document? = true
      def document = self
      def name = "document"
      def inspect = "#<#{self.class} root=#{root.inspect}>"
    end

    class NodeSet
      attr_reader :nodes

      def initialize(nodes = []) = (@nodes = nodes)

      def each(&blk) = @nodes.each(&blk)
      def each_with_index(&blk) = @nodes.each_with_index(&blk)
      def map(&blk) = @nodes.map(&blk)
      def flat_map(&blk) = @nodes.flat_map(&blk)
      def lazy = @nodes.lazy
      def select(&blk) = NodeSet.new(@nodes.select(&blk))
      def filter(&blk) = select(&blk)
      def reject(&blk) = NodeSet.new(@nodes.reject(&blk))
      def find(&blk) = @nodes.find(&blk)
      def detect(&blk) = find(&blk)
      def count(&blk) = blk ? @nodes.count(&blk) : @nodes.size
      def any?(&blk) = blk ? @nodes.any?(&blk) : !@nodes.empty?
      def all?(&blk) = @nodes.all?(&blk)
      def group_by(&blk) = @nodes.group_by(&blk)
      def sort_by(&blk) = @nodes.sort_by(&blk)
      def each_slice(n, &blk) = @nodes.each_slice(n, &blk)
      def sum(init = 0, &blk) = @nodes.sum(init, &blk)
      def inject(*args, &blk) = @nodes.inject(*args, &blk)
      def reduce(*args, &blk) = @nodes.reduce(*args, &blk)
      def each_with_object(memo, &blk) = @nodes.each_with_object(memo, &blk)
      def min_by(&blk) = @nodes.min_by(&blk)
      def max_by(&blk) = @nodes.max_by(&blk)
      def partition(&blk) = @nodes.partition(&blk)
      def filter_map(&blk) = @nodes.filter_map(&blk)
      def zip(*others) = @nodes.zip(*others)
      def take(n) = @nodes.take(n)
      def drop(n) = @nodes.drop(n)
      def uniq = NodeSet.new(@nodes.uniq)
      def reverse = NodeSet.new(@nodes.reverse)
      def none?(&blk) = @nodes.none?(&blk)
      def tally = @nodes.tally
      def entries = @nodes
      def to_a = @nodes
      def to_ary = @nodes
      def size = @nodes.size
      def length = @nodes.size
      def empty? = @nodes.empty?
      def first(*n) = n.empty? ? @nodes.first : @nodes.first(n[0])
      def last = @nodes.last
      def [](*i) = @nodes[*i]
      def slice(*i) = @nodes[*i]
      def +(other) = NodeSet.new((@nodes + other.to_a).uniq)
      def |(other) = self + other
      def index(node) = @nodes.index(node)
      def include?(node) = @nodes.include?(node)

      def text = @nodes.map(&:text).join
      def inner_text = text
      def to_s = @nodes.map(&:to_s).join
      def to_html(options = {}) = @nodes.map { |n| n.to_html(options) }.join
      def inner_html = @nodes.map(&:inner_html).join
      def attr(key) = @nodes.empty? ? nil : @nodes.first[key]

      def css(*s) = NodeSet.new(@nodes.flat_map { |n| n.css(*s).to_a }.uniq)
      def xpath(*s) = NodeSet.new(@nodes.flat_map { |n| n.xpath(*s).to_a }.uniq)
      def search(*s) = NodeSet.new(@nodes.flat_map { |n| n.search(*s).to_a }.uniq)
      def at_css(s) = css(s).first
      def at_xpath(s) = xpath(s).first
      def at(s) = search(s).first

      def inspect = "[#{@nodes.map(&:inspect).join(", ")}]"

      def push(node) = NodeSet.new(@nodes + [node])
      def <<(node) = push(node)
      def -(other) = NodeSet.new(@nodes - other.to_a)
      def &(other) = NodeSet.new(@nodes & other.to_a)
      def ==(other) = other.is_a?(NodeSet) && @nodes == other.to_a

      # --- editing: applied to every node ---
      def remove = (@nodes.each(&:unlink); self)
      def unlink = remove
      def wrap(markup) = (@nodes.each { |n| n.wrap(markup) }; self)
      def before(x) = (first&.before(x); self)
      def after(x) = (last&.after(x); self)
      def add_class(n) = (@nodes.each { |x| x.add_class(n) }; self)
      def append_class(n) = (@nodes.each { |x| x.append_class(n) }; self)
      def remove_class(n = nil) = (@nodes.each { |x| x.remove_class(n) }; self)
      def remove_attr(k) = (@nodes.each { |x| x.remove_attribute(k) }; self)
      def remove_attribute(k) = remove_attr(k)
      def set(k, v) = (@nodes.each { |x| x[k] = v }; self)
      def []=(k, v) = set(k, v)
      def content=(s) = @nodes.each { |x| x.content = s }
      def inner_html=(s) = @nodes.each { |x| x.inner_html = s }
      def children = NodeSet.new(@nodes.flat_map { |n| n.children.to_a })
      def traverse(&blk) = (@nodes.each { |n| n.traverse(&blk) }; self)
    end
  end

  module HTML4
    class Document < Nokogiri::XML::Document
      def self.parse(src, url = nil, encoding = nil, options = nil) = new(__native__(:XML, :parse_html, Nokogiri.utf8(src, encoding)), 0)

      def html_document? = true
      def fragment(tags = nil) = Nokogiri::HTML4::DocumentFragment.new(self, tags)

      def title
        t = at_css("title")
        t.nil? ? nil : t.text
      end

      def to_html(_options = {}) = __native__(:XML, :html_document, @handle)
      def to_xml = to_html
      def to_s = to_html
    end

    class DocumentFragment < Nokogiri::XML::DocumentFragment
      def self.parse(tags, *_rest) = new(Nokogiri::HTML4::Document.new, tags)
    end

    Element = Nokogiri::XML::Element
    NodeSet = Nokogiri::XML::NodeSet
  end

  # Nokogiri::HTML is Nokogiri::HTML4
  module HTML
    Document = Nokogiri::HTML4::Document
    DocumentFragment = Nokogiri::HTML4::DocumentFragment
    Element = Nokogiri::XML::Element
    NodeSet = Nokogiri::XML::NodeSet
  end
end
