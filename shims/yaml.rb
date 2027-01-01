# `require "yaml"` for RuBEAM (Psych is a binding to libyaml, a C library).
# A YAML 1.1 subset in plain Ruby: what config files and Rails use. Block and
# flow collections, plain/quoted scalars with Psych's type resolution, block
# scalars (| and >), anchors/aliases, `<<` merge keys, comments, documents.
# The emitter writes Psych's layout for strings, numbers, symbols, arrays and
# hashes.
module Psych
  VERSION = "5.2.6"
  LIBYAML_VERSION = "0.2.5"

  class Exception < ::RuntimeError; end
  class BadAlias < Exception; end
  class AliasesNotEnabled < BadAlias; end
  class DisallowedClass < Exception
    def initialize(action = "load", klass_name = "")
      super("Tried to #{action} unspecified class: #{klass_name}")
    end
  end

  class SyntaxError < Exception
    attr_reader :file, :line, :column, :offset, :problem, :context

    def initialize(file = nil, line = 0, col = 0, offset = 0, problem = "", context = "")
      @file = file
      @line = line
      @column = col
      @offset = offset
      @problem = problem
      @context = context
      super("(#{file || "<unknown>"}): #{problem} at line #{line} column #{col}")
    end
  end

  # --- loading -----------------------------------------------------------------

  class Parser
    Line = Struct.new(:indent, :text, :num)

    def initialize(src, symbolize_names: false, aliases: true, permitted_classes: :all, permitted_symbols: [], filename: nil)
      @permitted = permitted_classes
      @permitted_symbols = permitted_symbols
      @symbolize = symbolize_names
      @aliases = aliases
      @filename = filename
      @anchors = {}
      @raw = src.to_s.lines.map(&:chomp)
      # (in a local first, which is built in linear time: an Array is a list here)
      lines = []
      @flow = 0
      @raw.each_with_index do |raw, i|
        text = strip_comment(raw)
        next if text.strip.empty?

        lines << Line.new(text.length - text.lstrip.length, text.rstrip, i + 1)
      end
      @lines = lines
      @last = 0
    end

    def documents
      docs = []
      current = []
      marked = false
      # (`--- !ruby/object:X`: the document is an X)
      tags = {}
      left = @lines
      loop do
        body = left.take_while { |l| l.indent != 0 || !(l.text == "---" || l.text == "..." || l.text.start_with?("--- ")) }
        current += body
        mark, *left = left.drop(body.size)
        break if mark.nil?

        if mark.text == "..."
          docs << current
          current = []
          marked = false
          next
        end
        docs << current if !current.empty? || marked
        marked = true
        current = []
        rest = mark.text.sub(/\A---\s*/, "")
        if rest.start_with?("!ruby/object:") && !rest.include?(" ")
          tags[docs.size] = rest
        else
          current << Line.new(0, rest, mark.num) unless rest.empty?
        end
      end
      docs << current if marked || !current.empty? || docs.empty?
      docs.each_with_index.map do |lines, i|
        @lines = lines
        doc = lines.empty? ? nil : parse_node(lines.first.indent)
        tags[i] ? revive(tags[i], doc) : doc
      end
    end

    private

    # What's before a quote, or a bracket, that begins a value: `--- `, `- `, `key: `, a tag or an anchor. (Another is a
    # character of a plain value: `a: foo "bar`.) Within brackets a comma too
    PROPS = /(?:[&!]\S*\s+)*/
    VALUE_OPENS = /\A\s*(?:---\s+)?(?:[-?]\s+)*#{PROPS}(?:(?:"(?:\\.|[^"\\])*"|'(?:''|[^'])*'|[^\s"'\[{](?:(?!:\s).)*):\s+)?#{PROPS}\z/
    FLOW_OPENS = /(?:\A|[\[{,]|:\s|["']\s*:)\s*#{PROPS}\z/

    def strip_comment(s)
      # (without a comment all there is to know is whether its brackets go on in the next line)
      return s if !s.include?("#") && @flow == 0 && !s.match?(/[\[{][^\]}]*\z/)
      return "" if s.lstrip.start_with?("#")

      quote = nil
      closed = nil
      skip = false
      s.each_char.with_index do |c, i|
        if skip
          skip = false
        elsif quote
          if quote == '"' ? c == "\\" : c == "'" && s[i + 1] == "'" # (\" and '' are in the string)
            skip = true
          elsif c == quote
            quote = nil
            closed = i
          end
        elsif c == '"' || c == "'"
          quote = c if s[0...i].match?(@flow > 0 ? FLOW_OPENS : VALUE_OPENS)
        elsif c == "[" || c == "{"
          @flow += 1 if @flow > 0 || s[0...i].match?(VALUE_OPENS)
        elsif (c == "]" || c == "}") && @flow > 0
          @flow -= 1
        elsif c == "#" && i > 0 && (s[i - 1] =~ /\s/ || closed == i - 1) # ('a'# comment)
          return s[0...i]
        end
      end
      s
    end

    def error(msg, line = nil)
      raise SyntaxError.new(@filename, line || peek&.num || 0, 1, 0, msg, "while parsing")
    end

    # The lines still to be read: taken from the front, as reaching into a long list walks it.
    def peek = @lines.first

    def advance
      @last = @lines.shift.num
    end

    def parse_node(indent)
      l = peek
      return nil if l.nil? || l.indent < indent

      t = l.text.strip
      if t == "-" || t.start_with?("- ")
        parse_seq(l.indent)
      elsif mapping_line?(t)
        parse_map(l.indent)
      else
        advance
        scalar_or_flow(t, l.indent)
      end
    end

    def mapping_line?(t)
      return false if t.start_with?("[", "{")

      !key_split(t).nil?
    end

    # "key: value" -> [key, value]; respects quotes
    def key_split(t)
      if t.start_with?('"', "'")
        q = t[0]
        i = 1
        i += (t[i] == "\\" && q == '"' ? 2 : 1) while i < t.length && t[i] != q
        rest = t[(i + 1)..] || ""
        return nil unless rest == ":" || rest.start_with?(": ")

        return [t[0..i], rest[1..].strip]
      end
      return [t[0..-2], ""] if t.end_with?(":") && !t.start_with?(":") || (t.end_with?(":") && t.length > 1 && t.count(":") > 1 && t[0] == ":")
      i = t.index(": ")
      return nil if i.nil?

      [t[0...i], t[(i + 2)..].strip]
    end

    def parse_seq(indent)
      out = []
      anchor = nil
      while (l = peek) && l.indent == indent && (l.text.strip == "-" || l.text.strip.start_with?("- "))
        rest = l.text.strip == "-" ? "" : l.text.strip[2..].strip
        if rest.empty?
          advance
          out << (peek && peek.indent > indent ? parse_node(peek.indent) : nil)
        elsif rest == "-" || rest.start_with?("- ") || mapping_line?(rest)
          # an inline nested node: reparse the remainder as if on its own line
          @lines.shift
          @lines.unshift(Line.new(indent + 2, " " * (indent + 2) + rest, l.num))
          out << parse_node(indent + 2)
        else
          advance
          out << value_of(rest, indent)
        end
      end
      out
    end

    def parse_map(indent)
      out = {}
      while (l = peek) && l.indent == indent
        t = l.text.strip
        break if t == "-" || t.start_with?("- ")

        pair = key_split(t)
        error("could not find expected ':'") if pair.nil?
        advance
        k, v = pair
        key = map_key(k)
        val =
          if v.empty?
            nxt = peek
            if nxt && (nxt.indent > indent || (nxt.indent == indent && (nxt.text.strip == "-" || nxt.text.strip.start_with?("- "))))
              parse_node(nxt.indent)
            end
          else
            value_of(v, indent)
          end
        if k == "<<"
          (val.is_a?(Array) ? val : [val]).each { |h| h.each { |hk, hv| out[hk] = hv unless out.key?(hk) } if h.is_a?(Hash) }
        else
          out[key] = val
        end
      end
      out
    end

    def map_key(k)
      v = scalar(k)
      v = v.to_sym if @symbolize && v.is_a?(String)
      v
    end

    # a value after "key: " or "- ": anchors, aliases, block scalars, flow, scalars
    def value_of(v, indent)
      if v.start_with?("&")
        name, rest = v[1..].split(/\s+/, 2)
        val =
          if rest.nil? || rest.empty?
            nxt = peek
            nxt && nxt.indent > indent ? parse_node(nxt.indent) : nil
          else
            value_of(rest, indent)
          end
        @anchors[name] = val
        return val
      end
      if v.start_with?("*")
        raise AliasesNotEnabled, "Alias parsing was not enabled. To enable it, pass `aliases: true` to `Psych::load` or `Psych::safe_load`." unless @aliases

        name = v[1..].strip
        raise BadAlias, "Unknown alias: #{name}" unless @anchors.key?(name)

        return @anchors[name]
      end
      if v.start_with?("!ruby/object:")
        tag, rest = v.split(/\s+/, 2)
        val =
          if rest.nil? || rest.empty?
            nxt = peek
            nxt && nxt.indent > indent ? parse_node(nxt.indent) : nil
          else
            value_of(rest, indent)
          end
        return revive(tag, val)
      end
      return block_scalar(v, indent) if v =~ /\A[|>][-+0-9]*\z/

      scalar_or_flow(v, indent)
    end

    def scalar_or_flow(v, indent)
      if v.start_with?("[", "{")
        text = v
        # a flow collection may continue on following lines
        while unbalanced?(text) && peek
          text += " " + peek.text.strip
          advance
        end
        return flow(text, 0).first
      end
      if (v.start_with?('"') && !closed_quote?(v, '"')) || (v.start_with?("'") && !closed_quote?(v, "'"))
        while peek
          v += "\n" + peek.text.strip
          advance
          break if closed_quote?(v, v[0])
        end
        return scalar(v.gsub(/\n/, " "))
      end
      # a plain scalar continued on more-indented lines
      while peek && peek.indent > indent && !mapping_line?(peek.text.strip) && !peek.text.strip.start_with?("- ")
        v += " " + peek.text.strip
        advance
      end
      scalar(v)
    end

    def closed_quote?(v, q)
      return false if v.length < 2

      if q == "'"
        v.end_with?("'") && v[1..-2].gsub("''", "").count("'") == 0
      else
        body = v[1..]
        i = 0
        while i < body.length
          return i == body.length - 1 if body[i] == '"'

          i += body[i] == "\\" ? 2 : 1
        end
        false
      end
    end

    def unbalanced?(t)
      depth = 0
      quote = nil
      t.each_char do |c|
        if quote
          quote = nil if c == quote
        elsif c == '"' || c == "'"
          quote = c
        elsif c == "[" || c == "{"
          depth += 1
        elsif c == "]" || c == "}"
          depth -= 1
        end
      end
      depth > 0
    end

    def block_scalar(head, indent)
      folded = head.start_with?(">")
      chomp = head.include?("-") ? :strip : (head.include?("+") ? :keep : :clip)
      body = []
      # block scalars keep blank lines and comments: read the raw source
      i = @last
      block_indent = nil
      @raw.drop(i).each do |line|
        if line.strip.empty?
          body << ""
          i += 1
          next
        end
        ind = line.length - line.lstrip.length
        break if ind <= indent

        block_indent ||= ind
        break if ind < block_indent

        body << line[block_indent..]
        i += 1
      end
      advance while peek && peek.num <= i
      trailing = body.reverse.take_while(&:empty?).size
      body = body[0...(body.size - trailing)]
      text =
        if folded
          body.chunk_while { |a, b| !a.empty? && !b.empty? && !a.start_with?(" ") && !b.start_with?(" ") }
              .map { |g| g.join(" ") }.join("\n").gsub(/\n\n/, "\n")
        else
          body.join("\n")
        end
      case chomp
      when :strip then text
      when :keep then text + "\n" * (trailing + 1)
      else body.empty? ? "" : text + "\n"
      end
    end

    # --- flow collections: [a, b] / {k: v} ---
    def flow(t, i)
      i = skip_ws(t, i)
      case t[i]
      when "["
        out = []
        i = skip_ws(t, i + 1)
        return [out, i + 1] if t[i] == "]"

        loop do
          v, i = flow(t, i)
          i = skip_ws(t, i)
          if t[i] == ":" && t[i + 1] == " "
            # [a: 1] is [{a => 1}]
            val, i = flow(t, i + 1)
            v = { v => val }
            i = skip_ws(t, i)
          end
          out << v
          if t[i] == ","
            i = skip_ws(t, i + 1)
            return [out, i + 1] if t[i] == "]"
          elsif t[i] == "]"
            return [out, i + 1]
          else
            error("did not find expected ',' or ']'")
          end
        end
      when "{"
        out = {}
        i = skip_ws(t, i + 1)
        return [out, i + 1] if t[i] == "}"

        loop do
          k, i = flow_scalar(t, i, true)
          i = skip_ws(t, i)
          if t[i] == ":"
            v, i = flow(t, i + 1)
          else
            v = nil
          end
          out[@symbolize && k.is_a?(String) ? k.to_sym : k] = v
          i = skip_ws(t, i)
          if t[i] == ","
            i = skip_ws(t, i + 1)
            return [out, i + 1] if t[i] == "}"
          elsif t[i] == "}"
            return [out, i + 1]
          else
            error("did not find expected ',' or '}'")
          end
        end
      else
        flow_scalar(t, i, false)
      end
    end

    def skip_ws(t, i)
      i += 1 while i < t.length && t[i] =~ /\s/
      i
    end

    def flow_scalar(t, i, key)
      i = skip_ws(t, i)
      if t[i] == '"' || t[i] == "'"
        q = t[i]
        j = i + 1
        while j < t.length
          if t[j] == "\\" && q == '"'
            j += 2
          elsif t[j] == q && q == "'" && t[j + 1] == "'"
            j += 2
          elsif t[j] == q
            break
          else
            j += 1
          end
        end
        return [scalar(t[i..j]), j + 1]
      end
      if t[i] == "*"
        j = i + 1
        j += 1 while j < t.length && t[j] !~ /[\s,\]}]/
        return [@anchors.fetch(t[(i + 1)...j]) { raise BadAlias, "Unknown alias: #{t[(i + 1)...j]}" }, j]
      end
      j = i
      while j < t.length
        c = t[j]
        break if c == "," || c == "]" || c == "}"
        break if c == ":" && (t[j + 1] == " " || t[j + 1] == "," || t[j + 1] == "}" || t[j + 1].nil?) && (key || j > i)

        j += 1
      end
      [scalar(t[i...j].strip), j]
    end

    public

    # Psych's resolution of a plain/quoted scalar
    def scalar(s)
      return nil if s.nil?

      if s.start_with?('"') && s.end_with?('"') && s.length >= 2
        return unescape(s[1..-2])
      end
      return s[1..-2].gsub("''", "'") if s.start_with?("'") && s.end_with?("'") && s.length >= 2

      case s
      when "", "~", "null", "Null", "NULL" then nil
      when "true", "True", "TRUE", "yes", "Yes", "YES", "on", "On", "ON" then true
      when "false", "False", "FALSE", "no", "No", "NO", "off", "Off", "OFF" then false
      when /\A[-+]?(0|[1-9][0-9_,]*)\z/ then s.delete("_,").to_i
      when /\A0o?[0-7_]+\z/ then s.delete("_o").to_i(8)
      when /\A0x[0-9a-fA-F_]+\z/ then s.delete("_")[2..].to_i(16)
      when /\A0b[01_]+\z/ then s.delete("_")[2..].to_i(2)
      when /\A[-+]?(\d[\d_]*)?\.\d[\d_]*([eE][-+]?\d+)?\z/, /\A[-+]?\d[\d_]*(\.\d*)?[eE][-+]?\d+\z/, /\A[-+]?\d[\d_]*\.\z/
        s.delete("_").to_f
      when /\A[-+]?\.(inf|Inf|INF)\z/ then s.start_with?("-") ? -Float::INFINITY : Float::INFINITY
      when /\A\.(nan|NaN|NAN)\z/ then Float::NAN
      when /\A:("|')(.*)\1\z/ then symbol($2)
      when /\A:[^:\s].*\z/ then symbol(s[1..])
      when /\A\d{4}-\d{2}-\d{2}\z/
        permit!("Date")
        Date.iso8601(s, Date::GREGORIAN)
      else s
      end
    end

    # `!ruby/object:Klass` and its mapping, as Psych revives it: allocated, then
    # init_with(the mapping) if the class has it, else an ivar for each key
    def revive(tag, map)
      name = tag.delete_prefix("!ruby/object:")
      permit!(name)
      o = Object.const_get(name).allocate
      map ||= {}
      if o.respond_to?(:init_with)
        o.init_with(map)
        return o
      end

      map.reduce(o) do |acc, (k, v)|
        acc.instance_variable_set(:"@#{k}", v)
        acc
      end
    end

    def permit!(name)
      return if @permitted == :all || @permitted.any? { |c| c.to_s == name }

      raise DisallowedClass.new("load", name)
    end

    def symbol(name)
      permit!("Symbol")
      raise DisallowedClass.new("load", "Symbol") unless @permitted_symbols.empty? || @permitted_symbols.any? { |x| x.to_s == name }

      name.to_sym
    end

    def unescape(s)
      s.gsub(/\\(x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8}|.)/) do
        e = $1
        case e[0]
        when "n" then "\n"
        when "t" then "\t"
        when "r" then "\r"
        when "0" then "\0"
        when "e" then "\e"
        when "a" then "\a"
        when "b" then "\b"
        when "\\" then "\\"
        when '"' then '"'
        when "/" then "/"
        when " " then " "
        when "x", "u", "U" then [e[1..].to_i(16)].pack("U")
        else e
        end
      end
    end
  end

  # --- dumping -----------------------------------------------------------------

  module Emitter
    module_function

    def dump(obj, line_width: 0, indentation: 2)
      out = +"---"
      emit(obj, out, 0, :doc)
      out << "\n" unless out.end_with?("\n")
      out
    end

    def emit(obj, out, indent, ctx)
      case obj
      when Hash
        if obj.empty?
          out << " {}\n"
        else
          out << "\n" unless ctx == :seq
          first = ctx == :seq
          obj.each do |k, v|
            out << " " * indent unless first
            first = false
            out << scalar(k) << ":"
            emit(v, out, indent + 2, :map)
          end
        end
      when Array
        if obj.empty?
          out << " []\n"
        else
          out << "\n" unless ctx == :seq
          first = ctx == :seq
          obj.each do |v|
            out << " " * (ctx == :map ? indent - 2 : indent) unless first
            first = false
            out << "-"
            if v.is_a?(Hash) && !v.empty?
              out << " "
              emit(v, out, (ctx == :map ? indent - 2 : indent) + 2, :seq)
            elsif v.is_a?(Array) && !v.empty?
              out << " "
              emit(v, out, (ctx == :map ? indent - 2 : indent) + 2, :seq)
            else
              emit(v, out, indent + 2, :item)
            end
          end
        end
      when String
        if obj.include?("\n") && !obj.match?(/[^[:print:]\n]/)
          chomp = obj.end_with?("\n") ? (obj.end_with?("\n\n") ? "+" : "") : "-"
          out << " |#{chomp}\n"
          obj.chomp.split("\n", -1).each { |l| out << (l.empty? ? "\n" : " " * indent + l + "\n") }
        else
          out << " " << scalar(obj) << "\n"
        end
      when nil
        out << "\n"
      else
        out << " " << scalar(obj) << "\n"
      end
    end

    def scalar(v)
      case v
      when nil then ""
      when true then "true"
      when false then "false"
      when Symbol
        s = v.to_s
        needs_quote?(s) ? ":#{quote(s)}" : ":#{s}"
      when Integer then v.to_s
      when Float
        if v.nan? then ".nan"
        elsif v.infinite? then v > 0 ? ".inf" : "-.inf"
        else v.to_s
        end
      when String then needs_quote?(v) ? quote(v) : v
      when Date then v.to_s
      else needs_quote?(v.to_s) ? quote(v.to_s) : v.to_s
      end
    end

    def needs_quote?(s)
      return true if s.empty?
      return true if Parser.new("").scalar(s) != s
      return true if s =~ /\A[\s\-?:,\[\]{}#&*!|>'"%@`]/ || s =~ /[:#]\s|:\z|\s\z|\A\s/
      return true if s.include?("\n") || s =~ /[^[:print:]]/

      false
    end

    def quote(s)
      if s =~ /[^[:print:]]/ || s.include?("\n") || s.include?("'")
        '"' + s.gsub("\\", "\\\\\\\\").gsub('"', '\"').gsub("\n", "\\n").gsub("\t", "\\t").gsub("\r", "\\r").gsub("\e", "\\e") + '"'
      else
        "'#{s}'"
      end
    end
  end

  # tag <-> class tables (consulted by CRuby's Psych for custom tags)
  def self.load_tags = (@load_tags ||= {})
  def self.load_tags=(h)
    @load_tags = h
  end

  def self.dump_tags = (@dump_tags ||= {})
  def self.dump_tags=(h)
    @dump_tags = h
  end

  def self.load(yaml, permitted_classes: [Symbol], permitted_symbols: [], aliases: false, filename: nil, fallback: nil,
                symbolize_names: false, freeze: false, strict_integer: false)
    yaml = yaml.read if yaml.respond_to?(:read)
    docs = Parser.new(yaml, symbolize_names: symbolize_names, aliases: aliases, permitted_classes: permitted_classes,
                            permitted_symbols: permitted_symbols, filename: filename).documents
    docs.empty? ? fallback : docs.first
  end

  def self.safe_load(yaml, permitted_classes: [], permitted_symbols: [], aliases: false, filename: nil, fallback: nil,
                     symbolize_names: false, freeze: false, strict_integer: false)
    load(yaml, permitted_classes: permitted_classes, permitted_symbols: permitted_symbols, aliases: aliases,
               filename: filename, fallback: fallback, symbolize_names: symbolize_names)
  end

  def self.unsafe_load(yaml, filename: nil, fallback: false, symbolize_names: false, freeze: false, strict_integer: false)
    yaml = yaml.read if yaml.respond_to?(:read)
    docs = Parser.new(yaml, symbolize_names: symbolize_names, aliases: true, filename: filename).documents
    docs.empty? ? fallback : docs.first
  end

  def self.load_stream(yaml, filename: nil, fallback: [])
    docs = Parser.new(yaml, aliases: true, filename: filename).documents
    return docs.each { |d| yield d } if block_given?

    docs
  end

  def self.load_file(path, **kw) = File.open(path) { |f| load(f.read, filename: path, **kw) }
  def self.safe_load_file(path, **kw) = safe_load(File.read(path), filename: path, **kw)
  def self.unsafe_load_file(path, **kw) = unsafe_load(File.read(path), filename: path, **kw)

  # --- libyaml's events and node trees -----------------------------------------

  # In CRuby, libyaml streams events into a Psych::Handler, and handlers build
  # node trees out of them (TreeBuilder, Visitors::ToRuby, ScalarScanner). There
  # are no events here: the parser above is plain Ruby and its result is the
  # loaded objects. A class that would carry an event or a node raises, naming
  # what to use instead, rather than being missing (a NameError says nothing)
  # or making a stand-in that holds none of what it should.
  class NoEvents
    def self.new(*)
      unavailable(name)
    end

    def self.unavailable(name)
      raise NotImplementedError, "#{name} is CRuby's Psych, which streams libyaml's events into a handler and builds node trees from them; RuBEAM's YAML is a loader in plain Ruby: YAML.load (any class), YAML.safe_load (the permitted ones) or YAML.load_stream gives the loaded objects"
    end
  end

  class Handler < NoEvents; end
  class TreeBuilder < Handler; end
  class Streaming < Handler; end
  class Stream < NoEvents; end
  class ScalarScanner < NoEvents; end
  class ClassLoader < NoEvents; end
  class Coder < NoEvents; end

  module Nodes
    class Node < NoEvents; end
    class Stream < Node; end
    class Document < Node; end
    class Mapping < Node; end
    class Sequence < Node; end
    class Scalar < Node; end
    class Alias < Node; end
  end

  module Visitors
    class Visitor < NoEvents; end
    class ToRuby < Visitor; end
    class YAMLTree < Visitor; end
    class DepthFirst < Visitor; end
    class NoAliasRuby < ToRuby; end
  end

  class AnchorNotDefined < Exception; end
  class DisallowedInstanceVariables < Exception; end

  def self.parse(*) = NoEvents.unavailable("Psych.parse")
  def self.parse_file(*) = NoEvents.unavailable("Psych.parse_file")
  def self.parse_stream(*) = NoEvents.unavailable("Psych.parse_stream")

  def self.dump(obj, io = nil, **opts)
    s = Emitter.dump(obj, **opts.slice(:line_width, :indentation))
    return s if io.nil?

    io.write(s)
    io
  end

  def self.safe_dump(obj, io = nil, **opts) = dump(obj, io, **opts)
  def self.dump_stream(*objs) = objs.map { |o| Emitter.dump(o) }.join
  def self.to_json(obj) = JSON.generate(obj)
  def self.libyaml_version = [0, 2, 5]
end

YAML = Psych unless defined?(YAML)

class Object
  def to_yaml(**opts) = Psych.dump(self, **opts)
end

module Kernel
  def y(*objs) = objs.each { |o| puts Psych.dump(o) }
end
