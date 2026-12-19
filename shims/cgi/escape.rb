# CGI's escaping functions (`cgi/escape` is a C extension in CRuby).
class CGI
  TABLE_FOR_ESCAPE_HTML__ = { "'" => "&#39;", "&" => "&amp;", '"' => "&quot;", "<" => "&lt;", ">" => "&gt;" }.freeze

  # (natively: a gsub with a Hash took 2.8 µs, 16 times on a page listing 10 records)
  def self.escapeHTML(s)
    s = s.to_s
    __native__(:View, :escape_html, s) || s.gsub(/['&"<>]/, TABLE_FOR_ESCAPE_HTML__)
  end
  def self.escape_html(s) = escapeHTML(s)
  def self.h(s) = escapeHTML(s)

  def self.unescapeHTML(s)
    s.to_s.gsub(/&(apos|amp|quot|gt|lt|#[0-9]+|#[xX][0-9A-Fa-f]+);/) do
      m = $1
      case m
      when "apos" then "'"
      when "amp" then "&"
      when "quot" then '"'
      when "gt" then ">"
      when "lt" then "<"
      else
        code = m.start_with?("#x", "#X") ? m[2..].to_i(16) : m[1..].to_i
        code < 0x110000 ? [code].pack("U") : "&#{m};"
      end
    end
  end

  def self.unescape_html(s) = unescapeHTML(s)

  # URL-encoding (application/x-www-form-urlencoded)
  def self.escape(s)
    s.to_s.b.gsub(/[^a-zA-Z0-9_.\-~ ]/) { |c| c.bytes.map { |b| "%%%02X" % b }.join }.tr(" ", "+")
  end

  def self.unescape(s)
    s.to_s.tr("+", " ").gsub(/%([0-9a-fA-F]{2})/) { [$1.to_i(16)].pack("C") }
  end

  def self.escapeURIComponent(s) = escape(s).gsub("+", "%20")
  def self.unescapeURIComponent(s) = s.to_s.gsub(/%([0-9a-fA-F]{2})/) { [$1.to_i(16)].pack("C") }
end
