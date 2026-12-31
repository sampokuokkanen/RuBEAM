# redcarpet for RuBEAM: the Ruby half of a port of redcarpet 3.6.1 and its C extension,
# Copyright (c) 2009, Natacha Porté; Copyright (c) 2015, Vicent Marti; MIT license.
# The parser and the HTML renderers are RuBEAM.Native.Markdown (lib/rubeam/native/markdown.ex).
module Redcarpet
  VERSION = "3.6.1"

  class Markdown
    attr_reader :renderer

    # (each a bit, in this order, in the native half)
    EXTENSIONS = %i[
      no_intra_emphasis tables fenced_code_blocks disable_indented_code_blocks autolink strikethrough underline
      highlight quote lax_spacing space_after_headers superscript footnotes
    ].freeze
    private_constant :EXTENSIONS

    def initialize(renderer, *extensions)
      raise ArgumentError, "wrong number of arguments (given #{extensions.size + 1}, expected 1..2)" if extensions.size > 1
      given = !extensions.empty?
      extensions = extensions.first
      Render.__check_hash(extensions) if given
      renderer = renderer.new if renderer.is_a?(Class)
      raise TypeError, "Invalid Renderer instance given" unless renderer.is_a?(Render::Base)

      @extensions = given ? Render.__flags(EXTENSIONS, extensions) : 0
      # a # in a fenced code block is a comment, not a header
      @extensions |= 4 if renderer.is_a?(Render::HTML_TOC)
      renderer.__merge_options(extensions) if given
      @renderer = renderer
    end

    # The renderer's own methods, called from the parser. It's a value, so it comes
    # back too, as the method left it: what `header` adds to an ivar is there for
    # `postprocess`, and in `markdown.renderer` afterwards.
    CALL = lambda do |r, name, a, b, c|
      answer =
        case name
        when "normal_text" then r.normal_text(a)
        when "paragraph" then r.paragraph(a)
        when "link" then r.link(a, b, c)
        when "codespan" then r.codespan(a)
        when "emphasis" then r.emphasis(a)
        when "double_emphasis" then r.double_emphasis(a)
        when "list_item" then r.list_item(a, b)
        when "list" then r.list(a, b)
        when "header" then r.header(a, b)
        when "block_code" then r.block_code(a, b)
        when "table_cell"
          # (whether it's a header's came later: a method with two parameters isn't told)
          r.method(:table_cell).arity == 3 ? r.table_cell(a, b, c) : r.table_cell(a, b)
        when "table_row" then r.table_row(a)
        when "table" then r.table(a, b)
        when "linebreak" then r.linebreak
        when "image" then r.image(a, b, c)
        when "autolink" then r.autolink(a, b)
        when "entity" then r.entity(a)
        when "raw_html" then r.raw_html(a)
        when "block_html" then r.block_html(a)
        when "block_quote" then r.block_quote(a)
        when "hrule" then r.hrule
        when "triple_emphasis" then r.triple_emphasis(a)
        when "strikethrough" then r.strikethrough(a)
        when "superscript" then r.superscript(a)
        when "underline" then r.underline(a)
        when "highlight" then r.highlight(a)
        when "quote" then r.quote(a)
        when "footnote_ref" then r.footnote_ref(a)
        when "footnote_def" then r.footnote_def(a, b)
        when "footnotes" then r.footnotes(a)
        when "doc_header" then r.doc_header
        when "doc_footer" then r.doc_footer
        end
      [answer, r]
    end
    private_constant :CALL

    def render(text)
      Render.__check_string(text)
      renderer = @renderer
      text = renderer.preprocess(text) if renderer.respond_to?(:preprocess)
      html = nil
      unless text.nil?
        Render.__check_string(text)
        html, renderer = __native__(:Markdown, :render, text.to_s, @extensions, renderer.__config, renderer, CALL)
        html = renderer.postprocess(html) if renderer.respond_to?(:postprocess)
      end
      # (nothing is written where the renderer keeps nothing: a Markdown in a constant is shared by every process)
      @renderer = renderer
      html
    end
  end

  module Render
    def self.__check_hash(x)
      raise TypeError, "wrong argument type #{__type(x)} (expected Hash)" unless x.is_a?(Hash)
    end

    def self.__check_string(x)
      raise TypeError, "wrong argument type #{__type(x)} (expected String)" unless x.is_a?(String)
    end

    def self.__type(x) = x.nil? || x == true || x == false ? x.inspect : x.class.name

    # (only `true` turns one on, as in the C)
    def self.__flags(names, options)
      bits = 0
      names.each_with_index { |name, i| bits |= 1 << i if options[name] == true }
      bits
    end

    class Base
      CALLBACKS = %i[
        block_code block_quote block_html header hrule list list_item paragraph table table_row table_cell footnotes
        footnote_def autolink codespan double_emphasis emphasis underline highlight quote image linebreak link raw_html
        triple_emphasis strikethrough superscript footnote_ref entity normal_text doc_header doc_footer
      ].freeze
      private_constant :CALLBACKS

      def initialize
        if instance_of?(Base)
          raise "The Redcarpet::Render::Base class cannot be instantiated. " \
            "Create an inheriting class instead to implement a custom renderer."
        end
        __setup("base", 0, nil, Base)
      end

      # What the parser needs: whose callbacks they are, their options, the methods
      # that replace them. A renderer whose `initialize` has no `super` has none.
      def __config = @__config || ["base", 0, [], nil, 1, 6]

      def __setup(kind, flags, attributes, base, min = 1, max = 6) # :nodoc:
        own = instance_of?(base) ? [] : CALLBACKS.select { |name| respond_to?(name) }.map(&:to_s)
        @__config = [kind, flags, own, attributes, min, max]
        @options ||= {}
      end

      def __merge_options(extensions) # :nodoc:
        @options = @options.merge(extensions)
      end
    end

    class HTML < Base
      OPTIONS = %i[
        escape_html filter_html no_images no_links prettify no_styles safe_links_only with_toc_data hard_wrap xhtml
      ].freeze
      private_constant :OPTIONS

      def initialize(*options)
        raise ArgumentError, "wrong number of arguments (given #{options.size}, expected 0..1)" if options.size > 1
        return __setup("html", 0, nil, HTML) if options.empty?

        options = options.first
        Render.__check_hash(options)
        @options = options
        attributes = options[:link_attributes]
        if attributes.is_a?(Hash)
          attributes = attributes.map { |name, value| " #{name}=\"#{value}\"" }.join
        elsif !attributes.nil?
          # (an error, but not before there's a link)
          attributes = [Render.__type(attributes)]
        end
        __setup("html", Render.__flags(OPTIONS, options), attributes, HTML)
      end
    end

    # The headers of a document as nested lists of links
    class HTML_TOC < Base
      def initialize(*options)
        raise ArgumentError, "wrong number of arguments (given #{options.size}, expected 0..1)" if options.size > 1
        return __setup("html_toc", 0, nil, HTML_TOC) if options.empty?

        options = options.first
        Render.__check_hash(options)
        @options = options
        levels = options[:nesting_level]
        min, max =
          if levels.respond_to?(:min) && levels.respond_to?(:max) then [levels.min, levels.max]
          elsif levels.is_a?(Integer) then [1, levels]
          else [1, 6]
          end
        __setup("html_toc", options[:escape_html] == true ? 1 : 0, nil, HTML_TOC, min, max)
      end
    end

    class XHTML < HTML
      def initialize(extensions = {})
        super(extensions.merge(xhtml: true))
      end
    end

    # Typographic quotes, dashes and the like, in the HTML once it's rendered:
    # `include SmartyPants` in a renderer, or SmartyPants.render(html)
    module SmartyPants
      extend self

      def self.render(text) = postprocess(text)

      def postprocess(text)
        Render.__check_string(text)
        __native__(:Markdown, :smartypants, text.to_s)
      end
    end

    class SmartyHTML < HTML
      include SmartyPants
    end

    # For users' input: escape_html and safe_links_only, and no class on code blocks,
    # as a user could give any
    class Safe < HTML
      def initialize(extensions = {})
        super({ escape_html: true, safe_links_only: true }.merge(extensions))
      end

      def block_code(code, lang)
        "<pre><code>#{html_escape(code)}</code></pre>"
      end

      private

      ESCAPES = { "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", '"' => "&quot;", "'" => "&#x27;", "/" => "&#x2F;" }.freeze
      private_constant :ESCAPES

      def html_escape(string) = string.gsub(/['&"<>\/]/, ESCAPES)
    end
  end
end

require "redcarpet/compat"
