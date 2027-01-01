# `require "uri"` for RuBEAM: the parts web code uses. URI.parse and
# URI.join build URI::Generic / HTTP / HTTPS values; the www-form codecs and
# RFC 2396 escaping are native (RuBEAM::Native::Web).
module URI
  class Error < StandardError; end
  class InvalidURIError < Error; end
  class InvalidComponentError < Error; end
  class BadURIError < Error; end

  class Generic
    # (`URI === uri`)
    include URI

    attr_accessor :scheme, :userinfo, :host, :port, :path, :query, :fragment, :opaque

    COMPONENT = [:scheme, :userinfo, :host, :port, :registry, :path, :opaque, :query, :fragment].freeze

    def self.default_port = nil
    def self.component = self::COMPONENT

    def self.build(args)
      parts = args.is_a?(Hash) ? ::URI::Generic::COMPONENT.map { |c| args[c] } : args.dup
      new(*parts, nil, true)
    end

    # `rest` is the parser and whether to check the parts: given by a scheme
    # class of a library (GlobalID's URI::GID), which overrides check_* and
    # set_*. Our own URIs take the short way.
    def initialize(scheme, userinfo, host, port, registry, path, opaque = nil, query = nil, fragment = nil, *rest)
      return __set_parts(scheme, userinfo, host, port, path, opaque, query, fragment, rest[1]) unless rest.empty?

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
    def absolute = absolute?
    def relative? = @scheme.nil?
    def hierarchical? = @opaque.nil?
    def decoded_user = user && URI.decode_uri_component(user)
    def decoded_password = password && URI.decode_uri_component(password)

    # (an empty path is "/", the scheme and host in lower case)
    def normalize
      u = dup
      u.path = "/" if @path == "" && @host
      u.scheme = @scheme.downcase if @scheme
      u.host = @host.downcase if @host
      u
    end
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
    def host=(v)
      check_host(v)
      set_host(v)
    end

    def path=(v)
      check_path(v)
      set_path(v)
    end

    def query=(v)
      @query = v
    end

    def __set_parts(scheme, userinfo, host, port, path, opaque, query, fragment, check)
      check_scheme(scheme) if check
      @scheme = scheme
      @userinfo = userinfo
      @port = port.nil? ? self.class.default_port : port.to_i
      @opaque = opaque
      if check
        self.host = host
        self.path = path
      else
        set_host(host)
        set_path(opaque ? nil : (path || ""))
      end
      self.query = query
      @fragment = fragment
    end

    def check_scheme(_v) = true
    def check_host(_v) = true
    def check_path(_v) = true

    def set_host(v)
      @host = v
    end

    def set_path(v)
      @path = v
    end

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
    def authority = port == default_port ? host : "#{host}:#{port}"
    def origin = "#{scheme}://#{authority}"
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

  # mailto:joe@example.com?subject=Hi (as the uri gem's)
  class MailTo < Generic
    DEFAULT_PORT = nil
    COMPONENT = [:scheme, :to, :headers].freeze
    HEADER_REGEXP = /\A(?<hfield>(?:%\h\h|[!$'-.0-;@-Z_a-z~])*=(?:%\h\h|[!$'-.0-;@-Z_a-z~])*)(?:&\g<hfield>)*\z/
    # https://html.spec.whatwg.org/multipage/input.html#valid-e-mail-address
    EMAIL_REGEXP = /\A[a-zA-Z0-9.!\#$%&'*+\/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*\z/

    attr_reader :to, :headers

    def self.build(args)
      parts = Util.make_components_hash(self, args)
      to = parts[:to].is_a?(Array) ? parts[:to].join(",") : parts[:to].to_s
      headers = parts[:headers]
      query =
        case headers
        when nil then ""
        when Array then headers.map { |x| x.is_a?(Array) ? "#{x[0]}=#{x[1..].join}" : x.to_s }.join("&")
        when Hash then headers.map { |h, v| "#{h}=#{v}" }.join("&")
        else headers.to_s
        end
      super(scheme: parts[:scheme], opaque: query.empty? ? to : "#{to}?#{query}")
    end

    def initialize(*arg)
      super(*arg)
      @to = nil
      @headers = []
      @opaque = "?#{@query}" if @query && !@opaque
      raise InvalidComponentError, "missing opaque part for mailto URL" unless @opaque
      to, header = @opaque.split("?", 2)
      unless /\A(?:[^@,;]+@[^@,;]+(?:\z|[,;]))*\z/.match?(to.to_s)
        raise InvalidComponentError, "unrecognised opaque part for mailtoURL: #{@opaque}"
      end

      if arg[10]
        check_to(to)
        check_headers(header)
      end
      @to = to
      @headers = header_list(header)
    end

    def to=(v)
      check_to(v)
      @to = v
    end

    def headers=(v)
      check_headers(v)
      @headers = header_list(v)
    end

    def to_s
      s = "#{@scheme}:#{@to}"
      s += "?" + @headers.map { |x| x.join("=") }.join("&") unless @headers.empty?
      s += "##{@fragment}" if @fragment
      s
    end

    def to_mailtext
      to = URI.decode_www_form_component(@to)
      head = ""
      body = ""
      @headers.each do |name, value|
        value = URI.decode_www_form_component(value)
        case name
        when "body" then body = value
        when "to" then to += ", #{value}"
        else head += "#{URI.decode_www_form_component(name).capitalize}: #{value}\n"
        end
      end
      "To: #{to}\n#{head}\n#{body}\n"
    end
    alias to_rfc822text to_mailtext

    private
      def header_list(v) = v ? v.split("&").map { |x| x.split("=", 2) } : []

      def check_to(v)
        v.to_s.split(/[,;]/).each do |addr|
          unless /\A(?:%\h\h|[!$&-.0-;=@-Z_a-z~])*\z/.match?(addr)
            raise InvalidComponentError, "an address in 'to' is invalid as URI #{addr.dump}"
          end
          addr = URI.decode_uri_component(addr)
          unless EMAIL_REGEXP.match?(addr)
            raise InvalidComponentError, "an address in 'to' is invalid as uri-escaped addr-spec #{addr.dump}"
          end
        end
      end

      def check_headers(v)
        return if v.nil? || v.empty? || HEADER_REGEXP.match?(v)
        raise InvalidComponentError, "bad component(expected opaque component): #{v}"
      end
  end

  module Util
    # {component => value}, from a Hash or from values in the order of the class's components (all but the scheme)
    def self.make_components_hash(klass, args)
      parts = {}
      if args.is_a?(Hash)
        klass.component.each { |c| parts[c] = args.key?(c) ? args[c] : args[c.to_s] }
      else
        names = klass.component[1..]
        unless args.is_a?(Array) && args.size == names.size
          raise ArgumentError, "expected Array of or Hash of components of #{klass} (#{names.join(', ')})"
        end
        names.each_with_index { |c, i| parts[c] = args[i] }
      end
      parts[:scheme] = klass.name.split("::").last.downcase
      parts
    end
  end

  # schemes libraries add (URI::GID): written while the program loads
  @schemes = {}
  def self.register_scheme(scheme, klass)
    @schemes = @schemes.merge(scheme.to_s.upcase => klass)
  end

  def self.scheme_list = { "HTTP" => HTTP, "HTTPS" => HTTPS, "WS" => WS, "WSS" => WSS, "MAILTO" => MailTo }.merge(@schemes)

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
    scheme = scheme.downcase if scheme
    added = scheme && @schemes[scheme.upcase]
    return added.new(scheme, userinfo, host, port, nil, path, nil, query, fragment, nil, false) if added
    klass = case scheme&.downcase
            when "http" then HTTP
            when "https" then HTTPS
            when "ws" then WS
            when "wss" then WSS
            when "mailto" then MailTo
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
    # (CRuby's own source: an absolute URI alone, which gems check a string against)
    ABS_URI = %r{\A\s*+
        ([a-zA-Z][\-+.a-zA-Z\d]*):                           (?# 1: scheme)
        (?:
           ((?:[\-_.!~*'()a-zA-Z\d;?:@&=+$,]|%[a-fA-F\d][a-fA-F\d])(?:[\-_.!~*'()a-zA-Z\d;/?:@&=+$,\[\]]|%[a-fA-F\d][a-fA-F\d])*)                    (?# 2: opaque)
        |
           (?:(?:
             //(?:
                 (?:(?:((?:[\-_.!~*'()a-zA-Z\d;:&=+$,]|%[a-fA-F\d][a-fA-F\d])*)@)?        (?# 3: userinfo)
                   (?:((?:(?:[a-zA-Z0-9\-.]|%\h\h)+|\d(?:\d\d?)?\.\d(?:\d\d?)?\.\d(?:\d\d?)?\.\d(?:\d\d?)?|\[(?:(?:[a-fA-F\d](?:[a-fA-F\d](?:[a-fA-F\d][a-fA-F\d]?)?)?:)*(?:[a-fA-F\d](?:[a-fA-F\d](?:[a-fA-F\d][a-fA-F\d]?)?)?|\d(?:\d\d?)?\.\d(?:\d\d?)?\.\d(?:\d\d?)?\.\d(?:\d\d?)?)|(?:(?:[a-fA-F\d](?:[a-fA-F\d](?:[a-fA-F\d][a-fA-F\d]?)?)?:)*[a-fA-F\d](?:[a-fA-F\d](?:[a-fA-F\d][a-fA-F\d]?)?)?)?::(?:(?:[a-fA-F\d](?:[a-fA-F\d](?:[a-fA-F\d][a-fA-F\d]?)?)?:)*(?:[a-fA-F\d](?:[a-fA-F\d](?:[a-fA-F\d][a-fA-F\d]?)?)?|\d(?:\d\d?)?\.\d(?:\d\d?)?\.\d(?:\d\d?)?\.\d(?:\d\d?)?))?)\]))(?::(\d*))?))? (?# 4: host, 5: port)
               |
                 ((?:[\-_.!~*'()a-zA-Z\d$,;:@&=+]|%[a-fA-F\d][a-fA-F\d])+)                 (?# 6: registry)
               )
             |
             (?!//))                           (?# XXX: '//' is the mark for hostport)
             (/(?:[\-_.!~*'()a-zA-Z\d:@&=+$,]|%[a-fA-F\d][a-fA-F\d])*(?:;(?:[\-_.!~*'()a-zA-Z\d:@&=+$,]|%[a-fA-F\d][a-fA-F\d])*)*(?:/(?:[\-_.!~*'()a-zA-Z\d:@&=+$,]|%[a-fA-F\d][a-fA-F\d])*(?:;(?:[\-_.!~*'()a-zA-Z\d:@&=+$,]|%[a-fA-F\d][a-fA-F\d])*)*)*)?                    (?# 7: path)
           )(?:\?((?:[\-_.!~*'()a-zA-Z\d;/?:@&=+$,\[\]]|%[a-fA-F\d][a-fA-F\d])*))?                 (?# 8: query)
        )
        (?:\#((?:[\-_.!~*'()a-zA-Z\d;/?:@&=+$,\[\]]|%[a-fA-F\d][a-fA-F\d])*))?                  (?# 9: fragment)
      \s*\z}x
    private_constant :ABS_URI

    # Only this one of CRuby's: another raises KeyError
    def regexp = Hash.new { |_, k| raise KeyError, "URI's regexp #{k.inspect} isn't in RuBEAM" }.merge(ABS_URI: ABS_URI)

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
