# gem: base64
# RuBEAM: through pack and tr, 4 us each way for a token of 64 bytes. What the VM's own doesn't take, a String that isn't
# valid included, goes the gem's way.
module Base64
  module_function

  def strict_encode64(bin) = bin.instance_of?(String) ? __native__(:Digest, :base64, bin) : [bin].pack("m0")

  def strict_decode64(str)
    (__native__(:Digest, :decode64, str) if str.instance_of?(String)) || str.unpack1("m0")
  end

  def urlsafe_encode64(bin, padding: true)
    return __native__(:Digest, :url_base64, bin, padding ? true : false) if bin.instance_of?(String)
    str = [bin].pack("m0").tr("+/", "-_")
    padding ? str : str.delete("=")
  end

  def urlsafe_decode64(str)
    bin = __native__(:Digest, :url_decode64, str) if str.instance_of?(String)
    return bin if bin
    str = str.ljust((str.length + 3) & ~3, "=") if !str.end_with?("=") && str.length % 4 != 0
    str.tr("-_", "+/").unpack1("m0")
  end
end
