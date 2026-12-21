class OO < Hash
  def method_missing(n, *a)
    if n.end_with?("=")
      self[n.to_s.chomp("=").to_sym] = a[0]
    else
      self[n]
    end
  end
end
o = OO.new
o.a = 1
p o
class Cfg
  def initialize = @opts = {}
  def method_missing(n, *a)
    if n.end_with?("=")
      @opts[n.to_s.chomp("=").to_sym] = a[0]
    else
      @opts[n]
    end
  end
end
c = Cfg.new
c.ad = OO.new
c.ad.a = 1
c.ad.h = {}
c.ad.h.merge!(x: 1)
c.ad.h[:y] = 2
p c.ad
class Base
  class << self
    def instance = (@instance ||= new)
    private
      def method_missing(name, *args)
        instance.respond_to?(name) ? instance.public_send(name, *args) : super
      end
  end
  def go!(x = 1) = "went #{x}"
end
class Sub < Base; end
p Sub.go!(2), Sub.name
begin
  Sub.nope
rescue NoMethodError => e
  p e.class
end
