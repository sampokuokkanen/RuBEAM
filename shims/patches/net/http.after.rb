# A connection, and a response (its body is read in the block given to `request`,
# and asked for after it), are identities: see RuBEAM::Holder.
require "rubeam/holder"

module Net
  class HTTP
    include RuBEAM::Holder
  end

  class HTTPResponse
    include RuBEAM::Holder

    # Ruby's gives the socket an adapter whose block writes into the body, which here would be the
    # block's own copy of it. This one reads what's compressed, and writes the body itself.
    class Inflater
      include RuBEAM::Holder

      def read(clen, dest, ignore_eof = false)
        left = clen
        while left > 0
          data = @socket.__some([left, 16384].min)
          left -= data.bytesize
          @inflate.inflate(data) { |chunk| dest << chunk }
        end
        dest
      rescue EOFError
        raise unless ignore_eof
        dest
      end

      def read_all(dest)
        loop { @inflate.inflate(@socket.__some(16384)) { |chunk| dest << chunk } }
      rescue EOFError
        dest
      end
    end
  end
end

# URI#find_proxy, which net/http asks for each connection: here, and not in
# shims/uri.rb, as only this needs sockets and IPAddr. As in Ruby's uri/generic,
# without its JRuby branch.
require "ipaddr"
require "socket"

module URI
  class Generic
    def find_proxy(env = ENV)
      raise BadURIError, "relative URI: #{self}" if relative?
      name = "#{scheme.downcase}_proxy"
      if name == "http_proxy" && env.include?("REQUEST_METHOD")
        # (a CGI program: HTTP_PROXY is what the client's Proxy header says)
        found = env[name] || env["CGI_HTTP_PROXY"]
      else
        found = env[name]
        if found.nil? && (found = env[name.upcase]) && name == "http_proxy"
          warn "The environment variable HTTP_PROXY is discouraged.  Please use http_proxy instead."
        end
      end
      return if found.nil? || found.empty?

      if hostname
        begin
          addr = IPSocket.getaddress(hostname)
          return if /\A127\.|\A::1\z/.match?(addr)
        rescue SocketError
          addr = nil
        end
      end

      no_proxy = env["no_proxy"] || env["NO_PROXY"]
      return if no_proxy && !URI::Generic.use_proxy?(hostname, addr, port, no_proxy)
      URI.parse(found)
    end

    def self.use_proxy?(hostname, addr, port, no_proxy)
      hostname = hostname.downcase
      no_proxy.scan(/([^:,\s]+)(?::(\d+))?/).none? do |host, host_port|
        next false if host_port && port != host_port.to_i
        host = host.downcase
        next true if host.start_with?(".") ? hostname.end_with?(host) : ".#{hostname}".end_with?(".#{host}")
        begin
          addr && IPAddr.new(host).include?(addr)
        rescue IPAddr::InvalidAddressError
          false
        end
      end
    end
  end
end
