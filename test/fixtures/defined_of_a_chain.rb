module Conf
  class << self
    attr_accessor :app
  end
end
class App
  def routes = Rts.new
  def boom = raise("no")
  private def hid = 1
end
class Rts; def helpers = 1; end
class V
  if defined?(Conf.app.routes.helpers)
    puts "has"
  else
    puts "none"
  end
end
p defined?(Conf.app.routes), defined?(Conf.app), defined?(Conf.app.nil?), defined?(Conf.app.routes.helpers)
Conf.app = App.new
p defined?(Conf.app.routes), defined?(Conf.app.routes.helpers), defined?(Conf.app.routes.none), defined?(Conf.app.boom.x), defined?(Conf.app.hid)
x = nil
p defined?(x.foo), defined?(x.foo.bar), defined?([1].first.foo.bar), defined?(Conf.app.none.upcase), defined?(No.x), defined?(Conf.app.routes.helpers.succ)
def m(a) = defined?(a.routes.helpers) ? 1 : 2
p m(nil), m(App.new), m(3)
