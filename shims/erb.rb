# `require "erb"` for RuBEAM. A template becomes Ruby source, as in Ruby, which is
# compiled as a method when the program runs (RuBEAM.Eval; the next boot finds it in
# the cache). There are no bindings: `result(binding)` raises, `result_with_hash` works.
# (Views are compiled with the program instead: RuBEAM.Views.)
require "cgi/escape"
require "digest"

class ERB
  module Escape
    def self.html_escape(s) = CGI.escapeHTML(s.to_s)

    private def html_escape(s) = CGI.escapeHTML(s.to_s)
  end

  module Util
    def self.html_escape(s) = CGI.escapeHTML(s.to_s)
    def self.h(s) = html_escape(s)
    def self.url_encode(s) = s.to_s.gsub(/[^a-zA-Z0-9_\-.~]/) { |m| m.bytes.map { |b| format("%%%02X", b) }.join }
    def self.u(s) = url_encode(s)
    def html_escape(s) = CGI.escapeHTML(s.to_s)
    def h(s) = html_escape(s)
  end

  # the methods templates become
  class Template; end

  attr_reader :src
  attr_accessor :filename, :lineno

  def initialize(str, trim_mode: nil, eoutvar: "_erbout")
    @lineno = 1
    @src = Compiler.new(trim_mode).compile(str.to_s, eoutvar)
  end

  def location=(place)
    @filename = place[0]
    @lineno = place[1] || 1
  end

  def result(b = nil)
    raise NotImplementedError, "ERB#result(binding): there are no bindings in RuBEAM; give the template its values with result_with_hash" if b
    __render([], [])
  end

  def result_with_hash(hash) = __render(hash.keys, hash.values)

  def run(b = nil) = print(result(b))

  def def_method(mod, methodname, fname = "(ERB)")
    mod.module_eval("def #{methodname}\n#{@src}\nend\n", fname, @lineno - 1)
    methodname.to_sym
  end

  def __render(names, values)
    head = "(#{names.join(", ")})"
    name = "render_#{Digest::MD5.hexdigest("#{@filename}:#{@lineno}#{head}#{@src}")}"
    template = Template.new
    Template.module_eval("def #{name}#{head}\n#{@src}\nend\n", @filename || "(erb)", @lineno - 1) unless template.respond_to?(name)
    template.public_send(name, *values)
  end

  class Compiler
    def initialize(trim_mode)
      @trim = trim_mode.to_s
      raise NotImplementedError, "ERB: trim_mode #{trim_mode.inspect} isn't supported, only \"-\", \"<>\" and \">\"" unless ["", "-", "<>", ">", "0"].include?(@trim)
    end

    # each piece ends on the line it's on in the template, so errors have its lines
    def compile(str, out)
      code = +"#{out} = +''"
      pos = 0
      while (at = str.index("<%", pos))
        text = str[pos...at]
        if str[at, 3] == "<%%"
          code << text_code(out, text + "<%")
          pos = at + 3
          next
        end
        stop = close_of(str, at + 2)
        raise SyntaxError, "ERB: a <% without its %>" if stop.nil?
        inner = str[(at + 2)...stop]
        pos = stop + 2
        text, inner, pos = trimmed(str, at, text, inner, pos)
        code << text_code(out, text)
        inner_code = inner.gsub("%%>", "%>")
        case inner_code[0]
        when "#" then code << "\n" * inner_code.count("\n")
        when "=" then code << "; #{out} << ((#{inner_code[1..]}).to_s)"
        else code << ";#{inner_code}"
        end
        # (a newline taken away here is still a line of the template)
        code << "\n" if pos > stop + 2
      end
      code << text_code(out, str[pos..]) << "\n; #{out}"
    end

    private

    def close_of(str, from)
      while (stop = str.index("%>", from))
        return stop unless stop > 0 && str[stop - 1] == "%"
        from = stop + 2
      end
    end

    # what the trim mode takes away around a tag
    def trimmed(str, at, text, inner, pos)
      newline = str[pos] == "\n"
      case @trim
      when "-"
        if inner.start_with?("-")
          inner = inner[1..]
          text = text.sub(/^[ \t]*\z/, "")
        end
        if inner.end_with?("-")
          inner = inner[0...-1]
          pos += 1 if newline
        end
      when ">"
        pos += 1 if newline
      when "<>"
        pos += 1 if newline && line_starts_with_tag?(str, at)
      end
      [text, inner, pos]
    end

    def line_starts_with_tag?(str, at)
      start = at == 0 ? 0 : (str.rindex("\n", at - 1) || -1) + 1
      str[start, 2] == "<%"
    end

    def text_code(out, text)
      return "" if text.empty?
      "; #{out} << #{text.inspect}" + "\n" * text.count("\n")
    end
  end
end
