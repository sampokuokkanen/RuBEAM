# `require "uri"` for Corundum: the parts web code uses. URI.parse and
# URI.join build URI::Generic / HTTP / HTTPS values; the www-form codecs and
# RFC 2396 escaping are native (Corundum::Native::Web).
module URI
  class Error < StandardError; end
  class InvalidURIError < Error; end
  class InvalidComponentError < Error; end
  class BadURIError < Error; end

  class Generic
    attr_accessor :scheme, :userinfo, :host, :port, :path, :query, :fragment, :opaque

    def self.default_port = nil

    def initialize(scheme, userinfo, host, port, registry, path, opaque = nil, query = nil, fragment = nil, *rest)
      @scheme = scheme
      @userinfo = userinfo
      @host = host
      @port = port.nil? ? self.class.default_port : port.to_i
      @opaque = opaque
      @path = opaque ? nil : (path || "")
      @query = query
      @fragment = fragment
    end

    def default_port = self.class.default_port
    def hostname = @host.nil? ? nil : @host.delete_prefix("[").delete_suffix("]")
    def user = @userinfo.nil? ? nil : @userinfo.split(":", 2)[0]
    def password = @userinfo.nil? ? nil : @userinfo.split(":", 2)[1]
    def absolute? = !@scheme.nil?
    def relative? = @scheme.nil?
    def request_uri = @opaque ? nil : (@query.nil? ? (@path.empty? ? "/" : @path) : "#{@path.empty? ? '/' : @path}?#{@query}")

    def to_s
      s = +""
      s << "#{@scheme}:" if @scheme
      unless @host.nil?
        s << "//"
        s << "#{@userinfo}@" if @userinfo
        s << @host
        s << ":#{@port}" if @port && @port != default_port
      end
      s << (@opaque || @path)
      s << "?#{@query}" unless @query.nil?
      s << "##{@fragment}" unless @fragment.nil?
      s
    end

    def to_str = to_s
    def inspect = "#<#{self.class} #{self}>"
    def ==(other) = other.is_a?(Generic) && to_s == other.to_s
    def hash = to_s.hash
    def eql?(other) = self == other

    def merge(ref)
      ref = URI.parse(ref.to_s) unless ref.is_a?(Generic)
      return ref unless ref.scheme.nil?
      base = dup
      if !ref.host.nil?
        base.host = ref.host
        base.port = ref.port || default_port
        base.path = ref.path
        base.query = ref.query
      elsif ref.path.empty?
        base.query = ref.query unless ref.query.nil?
      elsif ref.path.start_with?("/")
        base.path = URI.__remove_dots(ref.path)
        base.query = ref.query
      else
        dir = base.path.include?("/") ? base.path[0..base.path.rindex("/")] : "/"
        base.path = URI.__remove_dots(dir + ref.path)
        base.query = ref.query
      end
      base.fragment = ref.fragment
      base
    end

    def +(ref) = merge(ref)
  end

  class HTTP < Generic
    def self.default_port = 80
  end

  class HTTPS < HTTP
    def self.default_port = 443
  end

  class WS < Generic
    def self.default_port = 80
  end

  class WSS < WS
    def self.default_port = 443
  end

  def self.__remove_dots(path)
    out = []
    path.split("/", -1).each do |seg|
      if seg == ".."
        out.pop if out.size > 1
      elsif seg != "."
        out << seg
      end
    end
    joined = out.join("/")
    path.end_with?("/.", "/..") ? joined + "/" : joined
  end

  def self.parse(str)
    s = str.to_s
    raise InvalidURIError, "bad URI (is not URI?): #{s.inspect}" if s.match?(/[\s<>"{}|\\^`]/) && !s.strip.empty?
    parts = __native__(:Web, :split, s)
    raise InvalidURIError, "bad URI (is not URI?): #{s.inspect}" if parts.nil?
    scheme, userinfo, host, port, path, query, fragment = parts
    klass = case scheme&.downcase
            when "http" then HTTP
            when "https" then HTTPS
            when "ws" then WS
            when "wss" then WSS
            else Generic
            end
    # `sqlite3::memory:?pool=5`: a scheme and no "/" after it is opaque, the
    # query with it (as both of CRuby's parsers do)
    if scheme && host.nil? && path && !path.empty? && !path.start_with?("/")
      opaque = query.nil? ? path : "#{path}?#{query}"
      return klass.new(scheme, nil, nil, nil, nil, nil, opaque, nil, fragment)
    end
    klass.new(scheme, userinfo, host, port, nil, path, nil, query, fragment)
  end

  def self.join(*strs) = strs.map { |s| s.is_a?(Generic) ? s : parse(s) }.reduce { |a, b| a.merge(b) }

  def self.encode_www_form_component(str, _enc = nil) = __native__(:Web, :encode_www_form_component, str.to_s)
  def self.decode_www_form_component(str, _enc = nil) = __native__(:Web, :decode_www_form_component, str.to_s)
  def self.encode_uri_component(str, _enc = nil) = encode_www_form_component(str).gsub("+", "%20")
  def self.decode_uri_component(str, _enc = nil) = __native__(:Web, :unescape, str.to_s)

  def self.encode_www_form(enum, _enc = nil)
    enum.map do |k, v|
      if v.nil?
        encode_www_form_component(k)
      elsif v.is_a?(Array)
        v.map { |x| "#{encode_www_form_component(k)}=#{encode_www_form_component(x)}" }.join("&")
      else
        "#{encode_www_form_component(k)}=#{encode_www_form_component(v)}"
      end
    end.join("&")
  end

  def self.decode_www_form(str, _enc = nil)
    return [] if str.nil? || str.empty?
    str.split(/[&;]/).map do |pair|
      k, v = pair.split("=", 2)
      [decode_www_form_component(k), decode_www_form_component(v || "")]
    end
  end

  def self.split(str)
    scheme, userinfo, host, port, path, query, fragment = __native__(:Web, :split, str.to_s)
    [scheme, userinfo, host, port&.to_s, nil, path, nil, query, fragment]
  end

  # URI::Parser / URI::RFC2396_Parser: escape, unescape, parse
  class RFC2396_Parser
    def escape(str, _unsafe = nil) = __native__(:Web, :escape, str.to_s)
    def unescape(str, _escaped = nil) = __native__(:Web, :unescape, str.to_s)
    def parse(str) = URI.parse(str)
    def split(str) = URI.split(str)
    def make_regexp(_schemes = nil) = %r{[a-zA-Z][\-+.a-zA-Z\d]*:(?:(?://(?:[^/?#]*)(?:[^?#]*))|(?:[^?#]*))(?:\?[^#]*)?(?:#.*)?}
  end

  class RFC3986_Parser < RFC2396_Parser; end
  Parser = RFC2396_Parser
  RFC2396_PARSER = RFC2396_Parser.new
  RFC3986_PARSER = RFC3986_Parser.new
  DEFAULT_PARSER = RFC3986_PARSER
end

module Kernel
  def URI(str) = str.is_a?(URI::Generic) ? str : URI.parse(str)
end
