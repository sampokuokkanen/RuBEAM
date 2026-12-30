# TLS for RuBEAM, on OTP's ssl application (RuBEAM::Native::Tls), and the certificates it
# checks. shims/openssl.rb has it loaded by the programs that name one of its classes.
require "openssl"
require "socket"

module OpenSSL
  module X509
    class X509Error < OpenSSLError; end
    class CertificateError < X509Error; end
    class StoreError < X509Error; end

    DEFAULT_CERT_FILE_ENV = "SSL_CERT_FILE"
    DEFAULT_CERT_DIR_ENV = "SSL_CERT_DIR"

    class Name
      include Comparable

      def initialize(parts = [])
        raise NotImplementedError, "OpenSSL::X509::Name.new on RuBEAM takes [[name, value], …]" unless parts.is_a?(Array)
        @parts = parts.map { |name, value, type| [name, value, type || { "C" => 19, "emailAddress" => 22, "DC" => 22 }[name] || 12] }
      end

      # [name, value, the number of its ASN.1 type]
      def to_a = @parts
      def to_s(format = nil)
        raise NotImplementedError, "OpenSSL::X509::Name#to_s on RuBEAM takes no format: to_utf8 is the one of RFC 2253" if format
        @parts.map { |name, value| "/#{name}=#{__native__(:Tls, :escape, value, :old)}" }.join
      end
      def to_utf8 = @parts.reverse.map { |name, value| "#{name}=#{__native__(:Tls, :escape, value, :rfc2253)}" }.join(",")
      def inspect = "#<OpenSSL::X509::Name #{to_utf8}>"
      def <=>(other) = other.is_a?(Name) ? to_s <=> other.to_s : nil
      def eql?(other) = other.is_a?(Name) && to_s == other.to_s
      def hash = to_s.hash
    end

    # A certificate that's read. (Making and signing one isn't here.)
    class Certificate
      # the certificates of a PEM text
      def self.load(text)
        ders = __native__(:Tls, :certificates, text)
        raise CertificateError, "no certificate in it" if ders.empty?
        ders.map { |der| new(der) }
      end

      def self.load_file(path) = load(File.binread(path))

      attr_reader :subject, :issuer, :serial, :version, :not_before, :not_after

      def initialize(text = nil)
        raise NotImplementedError, "RuBEAM reads certificates and doesn't make them: OpenSSL::X509::Certificate.new takes one's PEM or DER" if text.nil?
        @der = __native__(:Tls, :certificates, text.respond_to?(:to_der) ? text.to_der : text.to_s).first
        parts = @der && __native__(:Tls, :certificate, @der)
        raise CertificateError, "PEM_read_bio_X509: no certificate in it" unless parts
        @subject = Name.new(parts[0])
        @issuer = Name.new(parts[1])
        @serial = parts[2]
        @version = parts[3]
        @not_before = Time.utc(*parts[4])
        @not_after = Time.utc(*parts[5])
      end

      def to_der = @der
      def to_pem = __native__(:Tls, :pem, @der)
      alias to_s to_pem
      def check_private_key(key) = key.private? && __native__(:Tls, :key_of, @der, key.__form, key.to_der)
      def ==(other) = other.is_a?(Certificate) && @der == other.to_der
      def eql?(other) = self == other
      def hash = @der.hash
      def inspect = "#<OpenSSL::X509::Certificate subject=#{@subject.inspect}, issuer=#{@issuer.inspect}, serial=#{@serial}, not_before=#{@not_before}, not_after=#{@not_after}>"
    end

    # The authorities a connection trusts
    class Store
      def time=(_) = raise(NotImplementedError, "RuBEAM checks certificates' dates against the clock: OpenSSL::X509::Store#time= isn't supported")

      def initialize = @trusted = []

      def add_cert(cert)
        @trusted += [cert.to_der]
        self
      end

      def add_file(path)
        ders = File.file?(path) ? __native__(:Tls, :certificates, File.binread(path)) : []
        raise StoreError, "X509_LOOKUP_load_file: no certificate in #{path}" if ders.empty? || ders.any? { |der| __native__(:Tls, :certificate, der).nil? }
        @trusted += ders
        self
      end

      # (the files that have their subject's hash for a name, as c_rehash links them)
      def add_path(path)
        __native__(:Tls, :hashed, path).each { |f| @trusted += __native__(:Tls, :certificates, File.binread(f)) }
        self
      end

      # (the system's, or $SSL_CERT_FILE and $SSL_CERT_DIR)
      def set_default_paths
        @trusted += [true]
        nil
      end

      def flags=(flags)
        raise NotImplementedError, "OpenSSL::X509::Store#flags= isn't supported under RuBEAM (certificate revocation lists aren't checked)" unless flags == 0
      end

      def add_crl(_) = raise(NotImplementedError, "RuBEAM doesn't check certificate revocation lists")
      def __trusted = @trusted
    end
  end

  module SSL
    class SSLErrorWaitReadable < SSLError
      include IO::WaitReadable
    end

    class SSLErrorWaitWritable < SSLError
      include IO::WaitWritable
    end

    def self.verify_certificate_identity(cert, hostname) = __native__(:Tls, :names, cert.to_der, hostname)

    class SSLContext
      DEFAULT_PARAMS = { verify_mode: VERIFY_PEER, verify_hostname: true }.freeze
      METHODS = %i[TLS TLS_client TLS_server SSLv23 SSLv23_client SSLv23_server TLSv1_2 TLSv1_2_client TLSv1_2_server].freeze
      SESSION_CACHE_OFF = 0
      SESSION_CACHE_CLIENT = 1
      SESSION_CACHE_SERVER = 2
      SESSION_CACHE_BOTH = 3
      SESSION_CACHE_NO_AUTO_CLEAR = 0x80
      SESSION_CACHE_NO_INTERNAL_LOOKUP = 0x100
      SESSION_CACHE_NO_INTERNAL_STORE = 0x200
      SESSION_CACHE_NO_INTERNAL = 0x300

      # (sessions aren't kept, nor resumed: the cache's mode and the callback for new ones change nothing)
      SETTINGS__ = %i[ca_file ca_path cert_store cert key extra_chain_cert verify_mode verify_depth verify_hostname
                      timeout ssl_timeout options alpn_protocols session_cache_mode session_new_cb session_id_context].freeze
      attr_reader(*SETTINGS__, :min_version, :max_version, :ciphers)

      SETTINGS__.each do |name|
        define_method(:"#{name}=") do |value|
          __open!
          instance_variable_set(:"@#{name}", value)
        end
      end

      def initialize(version = nil)
        @mark = __native__(:Tls, :mark)
        @options = OP_ALL
        @verify_mode = VERIFY_NONE
        self.ssl_version = version if version
      end

      def set_params(params = {})
        params = DEFAULT_PARAMS.merge(params)
        params.each { |name, value| __send__("#{name}=", value) }
        if @verify_mode != VERIFY_NONE && !(@ca_file || @ca_path || @cert_store)
          @cert_store = X509::Store.new
          @cert_store.set_default_paths
        end
        params
      end

      def initialize_copy(_other)
        super
        @mark = __native__(:Tls, :mark)
      end

      # A socket or a server has a copy of it: a change after that would be lost, and with it maybe a check
      # (OpenSSL freezes it when a socket takes it)
      def __open!
        return unless __native__(:Tls, :taken, @mark)
        raise FrozenError, "can't modify frozen OpenSSL::SSL::SSLContext: an SSLSocket or SSLServer has it already. Set everything before you give it to one"
      end

      def __take = __native__(:Tls, :take, @mark)

      def add_certificate(cert, key, extra = nil)
        __open!
        raise ArgumentError, "public key mismatch" unless cert.check_private_key(key)
        raise NotImplementedError, "An SSLContext on RuBEAM has one certificate" if @cert
        @cert = cert
        @key = key
        @extra_chain_cert = extra
        self
      end

      def min_version=(version)
        __open!
        @min_version = __version(version)
      end

      def max_version=(version)
        __open!
        @max_version = __version(version)
      end

      def ssl_version=(name)
        __open!
        name = name.to_s.to_sym
        raise ArgumentError, "unknown SSL method `#{name}'" unless METHODS.include?(name)
        @min_version = @max_version = TLS1_2_VERSION if name.start_with?("TLSv1_2")
      end

      # (their names, as a list or with colons; TLS 1.3's are always the ones OTP has)
      def ciphers=(names)
        __open!
        names = names.split(/[:, ]/) if names.is_a?(String)
        @ciphers = names&.map { |n| n.is_a?(Array) ? n[0] : n }
      end

      { verify_callback: "use verify_mode or a cert_store", servername_cb: "give each name a server of its own", alpn_select_cb: "use alpn_protocols=, in the order you prefer",
        client_ca: "leave it out", ciphersuites: "TLS 1.3's are the ones OTP has", ecdh_curves: "leave it out", security_level: "leave it out" }.each do |name, instead|
        define_method(:"#{name}=") { |value| value.nil? ? nil : raise(NotImplementedError, "OpenSSL::SSL::SSLContext##{name}= isn't supported under RuBEAM: #{instead}") }
      end

      def setup = __native__(:Tls, :taken, @mark) ? nil : (__take; true)
      def freeze = (__take; self)
      def inspect = "#<OpenSSL::SSL::SSLContext>"
      def frozen? = __native__(:Tls, :taken, @mark)

      def __version(version)
        return version if version.nil? || version.is_a?(Integer)
        { "TLS1" => TLS1_VERSION, "TLS1_1" => TLS1_1_VERSION, "TLS1_2" => TLS1_2_VERSION, "TLS1_3" => TLS1_3_VERSION, "SSL3" => SSL3_VERSION }[version.to_s.sub("TLSv1", "TLS1")] ||
          raise(ArgumentError, "unrecognized version #{version.inspect}")
      end

      # (1.2 and 1.3, which is what OpenSSL's default security level leaves too)
      def __versions
        found = { TLS1_3_VERSION => ["tlsv1.3", OP_NO_TLSv1_3], TLS1_2_VERSION => ["tlsv1.2", OP_NO_TLSv1_2] }.filter_map do |version, (name, no)|
          name if version >= (@min_version || 0) && version <= (@max_version || version) && ((@options || 0) & no) == 0
        end
        found.empty? ? raise(SSLError, "no protocols available: RuBEAM speaks TLS 1.2 and 1.3") : found
      end

      def __trusted
        trusted = @cert_store ? @cert_store.__trusted : []
        files = X509::Store.new
        begin
          files.add_file(@ca_file) if @ca_file
        rescue X509::StoreError => e
          raise SSLError, "SSL_CTX_load_verify_file: #{e.message}"
        end
        files.add_path(@ca_path) if @ca_path
        trusted + files.__trusted
      end

      def __own
        return unless @cert
        raise SSLError, "SSL_CTX_use_PrivateKey: key values mismatch" unless @key && @cert.check_private_key(@key)
        [@cert.to_der, (@extra_chain_cert || []).map(&:to_der), @key.__form, @key.to_der]
      end
    end

    # A TCP connection that TLS is spoken on. Its handle is the socket's: what is read from
    # either is what was decrypted.
    class SSLSocket < BasicSocket
      def self.open(host, port, local_host = nil, local_port = nil, context: nil)
        new(TCPSocket.open(host, port, local_host, local_port), context || SSLContext.new)
      end

      # (closing it closes the socket below, whether sync_close says so or not: here nothing else would)
      attr_accessor :hostname, :sync_close
      attr_reader :io, :context
      alias to_io io

      def initialize(io, context = nil)
        raise NotImplementedError, "RuBEAM speaks TLS on a TCPSocket or UNIXSocket, not on a #{io.class}" if io.is_a?(SSLSocket) || !io.is_a?(BasicSocket)
        @io = io
        @context = context || SSLContext.new
        @context.__take
        self.__handle = __native__(:Tls, :handle, io.__tcp)
      end

      # (the socket's own)
      def timeout = @io.timeout
      def timeout=(seconds)
        @io.timeout = seconds
      end

      def __timeout = @io.__timeout
      def connect = __whole("connect")
      def accept = __whole("accept")

      def __whole(side)
        __shake(side)
        until __shaken(side)
          __native__(:Tls, :over, @tcp, __timeout) || raise(IO::TimeoutError, "Blocking operation timed out!")
        end
        self
      end

      def connect_nonblock(exception: true) = __nonblock("connect", exception)
      def accept_nonblock(exception: true) = __nonblock("accept", exception)

      # (starts it, and then says :wait_readable until it's over: to_io.wait_readable waits for that)
      def __nonblock(side, exception)
        __shake(side)
        return self if __native__(:Tls, :over, @tcp, 0) && __shaken(side)
        return :wait_readable unless exception
        raise SSLErrorWaitReadable, "read would block"
      end

      def __shake(side)
        return unless __native__(:Tls, :done, @tcp, side.to_sym).nil?
        c = @context
        __native__(:Tls, :start, @tcp, side.to_sym, @hostname, c.verify_hostname ? true : false, c.verify_mode || VERIFY_NONE, c.verify_depth,
          c.__trusted, c.__own, c.__versions, c.ciphers, c.alpn_protocols)
      end

      def __shaken(side) = __native__(:Tls, :done, @tcp, side.to_sym) && self

      def post_connection_check(hostname)
        cert = peer_cert
        raise SSLError, "Peer verification enabled, but no certificate received." if cert.nil?
        return true if SSL.verify_certificate_identity(cert, hostname)
        raise SSLError, "hostname \"#{hostname}\" does not match the server certificate"
      end

      def peer_cert
        der = __native__(:Tls, :peer_certificate, @tcp)
        der && X509::Certificate.new(der)
      end

      def peer_cert_chain = raise(NotImplementedError, "OTP doesn't give the other side's whole chain: peer_cert is its first")
      def cert = @context.cert
      def ssl_version = __info[0]
      # [name, version, bits, bits]
      def cipher = __info.then { |version, name, bits| [name, version, bits, bits] }
      def alpn_protocol = __info[3]
      def __info = __native__(:Tls, :info, @tcp) || raise(SSLError, "the handshake isn't done")
      def state = closed? ? "SSLERR" : "SSLOK "
      # (V_OK: a certificate that isn't fine ends the handshake, and connect says why)
      def verify_result
        raise NotImplementedError, "OpenSSL::SSL::SSLSocket#verify_result on RuBEAM has no number for what failed: the message of the error that connect or accept raised says it" if __native__(:Tls, :failed?, @tcp)
        return 0 if ((@context.verify_mode || VERIFY_NONE) & VERIFY_PEER) != 0
        raise NotImplementedError, "OpenSSL::SSL::SSLSocket#verify_result on RuBEAM needs VERIFY_PEER: without it nothing is checked"
      end

      def session = nil
      def session_reused? = false
      def session=(_)
      end

      def pending = __native__(:Tcp, :pending, @tcp)
      def addr = @io.addr
      def peeraddr(*) = @io.peeraddr
      def sysread(max, buffer = nil) = readpartial(max, buffer)
      def sysclose = close
      def stop = close

      # (ssl can't do it: the other side would see an error, or this one no answer)
      def close_write = raise(NotImplementedError, "RuBEAM can't close one side of a TLS connection: tell the other side where your data ends, or close it")
      alias close_read close_write
      def shutdown(_how = nil) = close_write
    end

    class SSLServer
      attr_accessor :start_immediately
      attr_reader :to_io

      def initialize(server, context)
        @to_io = server
        @context = context
        context.__take
        @start_immediately = true
      end

      def accept
        io = @to_io.accept
        begin
          s = SSLSocket.new(io, @context)
          s.sync_close = true
          s.accept if @start_immediately
          s
        # (a Timeout's too: nobody else has the socket)
        rescue Exception
          io.close
          raise
        end
      end

      def addr = @to_io.addr
      def listen(_backlog = nil) = 0
      def close = @to_io.close
      def closed? = @to_io.closed?
    end
  end
end
