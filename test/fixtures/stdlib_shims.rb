require "json"
require "date"
require "digest"
require "openssl"
require "delegate"
require "singleton"
require "securerandom"

h = JSON.parse('{"a": [1, 2.5, "xé", null, true], "b": {"c": -3e2}}')
p h, JSON.parse('{"k": 1}', symbolize_names: true)
puts h.to_json, JSON.pretty_generate({ "a" => [1, { "b" => [] }], "c" => {} })
puts [1e20, 1.5e-7, 0.1, -0.0].to_json

d = Date.new(2024, 1, 31)
p d, d >> 1, d + 30, d.wday, d.cweek, Date.parse("Mar 4, 2022"), d.strftime("%Y/%m/%d %a")
p (Date.new(2024, 1, 1)..Date.new(2024, 1, 3)).map(&:to_s), DateTime.new(2024, 1, 2, 3, 4, 5).to_s

p Digest::SHA256.hexdigest("abc"), OpenSSL::HMAC.hexdigest("SHA256", "key", "msg")
p SecureRandom.hex(4).size, SecureRandom.uuid.size

class Wrap < SimpleDelegator
  def extra = "x"
end
p Wrap.new([1, 2]).size, Wrap.new([1, 2]).extra

class Conf
  include Singleton
  def name = "c"
end
p Conf.instance.name

p [*"A".."C"], ("aa".."ad").to_a, "az".succ, "Zz".succ, "hello".delete("l"), "hello".count("a-z", "^l")

def fwd(...) = target(...)
def target(*a, **k, &b) = [a, k, b&.call]
def anon(*, **) = target(*, **)
p fwd(1, x: 2) { 3 }, anon(4, y: 5)

def guard(*errs)
  yield
rescue *errs
  :rescued
end
p guard(ZeroDivisionError) { 1 / 0 }

h = {}
h[:a], b = [1, 2]
p h, b
