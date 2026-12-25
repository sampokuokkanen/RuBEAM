# `require "resolv"`: Ruby's is a DNS client of its own over UDP sockets, with a
# class made at run time for each record type. Here the system's resolver answers
# (/etc/hosts, then DNS), through OTP. What isn't here (Resolv::DNS, reverse
# lookups) is a NameError or NoMethodError.
require "socket"
require "timeout"

class Resolv
  class ResolvError < StandardError; end
  class ResolvTimeout < Timeout::Error; end

  class IPv4
    Regex256 = /0|1(?:[0-9][0-9]?)?|2(?:[0-4][0-9]?|5[0-5]?|[6-9])?|[3-9][0-9]?/
    Regex = /\A((?:0|1(?:[0-9][0-9]?)?|2(?:[0-4][0-9]?|5[0-5]?|[6-9])?|[3-9][0-9]?))\.((?:0|1(?:[0-9][0-9]?)?|2(?:[0-4][0-9]?|5[0-5]?|[6-9])?|[3-9][0-9]?))\.((?:0|1(?:[0-9][0-9]?)?|2(?:[0-4][0-9]?|5[0-5]?|[6-9])?|[3-9][0-9]?))\.((?:0|1(?:[0-9][0-9]?)?|2(?:[0-4][0-9]?|5[0-5]?|[6-9])?|[3-9][0-9]?))\z/
  end

  class IPv6
    Regex_8Hex = /\A(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}\z/
    Regex_CompressedHex = /\A(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?::(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?\z/
    Regex_6Hex4Dec = /\A(?:[0-9A-Fa-f]{1,4}:){6}\d+\.\d+\.\d+\.\d+\z/
    Regex_CompressedHex4Dec = /\A(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?::(?:[0-9A-Fa-f]{1,4}:)*\d+\.\d+\.\d+\.\d+\z/
    Regex_8HexLinkLocal = /\A[Ff][Ee]80(?::[0-9A-Fa-f]{1,4}){7}%[-0-9A-Za-z._~]+\z/
    Regex_CompressedHexLinkLocal = /\A[Ff][Ee]80:(?:(?::[0-9A-Fa-f]{1,4}){1,7}|(?::[0-9A-Fa-f]{1,4})*:(?::[0-9A-Fa-f]{1,4})*)?:?%[-0-9A-Za-z._~]+\z/
    Regex = /#{Regex_8Hex}|#{Regex_CompressedHex}|#{Regex_6Hex4Dec}|#{Regex_CompressedHex4Dec}|#{Regex_8HexLinkLocal}|#{Regex_CompressedHexLinkLocal}/
  end

  AddressRegex = /#{IPv4::Regex}|#{IPv6::Regex}/

  def self.getaddresses(name) = __native__(:Server, :addresses, name.to_s)

  def self.getaddress(name)
    getaddresses(name).first || raise(ResolvError, "no address for #{name}")
  end

  def self.each_address(name, &block) = getaddresses(name).each(&block)
end
