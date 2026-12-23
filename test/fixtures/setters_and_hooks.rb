class G
  attr_accessor :host, :path
  def initialize(h, p, c)
    return __set(h, p, c) if c
    @host = h
  end
  def host=(v)
    check(v)
    set_host(v)
  end
  def path=(v)
    check_path(v)
    set_path(v)
  end
  def __set(h, p, c)
    self.host = h
    self.path = p
    @q = 1
  end
  def check(_) = true
  def check_path(_) = true
  def set_host(v)
    @host = v
  end
  def set_path(v)
    @path = v
  end
end
class S < G
  alias :app :host
  attr_reader :m
  def self.parse(h, p) = new(h, p, true)
  protected
    def set_path(v)
      set_m(v) unless defined?(@m) && @m
      super
    end
  private
    def check(h)
      super
    end
    def check_path(v) = set_m(v)
    def set_m(v)
      @m = v.upcase
    end
end
s = S.parse("h", "p")
p s.host, s.app, s.m, s.path
