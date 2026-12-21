class Box
  attr_accessor :v, :w
end
class App
  def initialize = @cfg = Box.new
  def cfg = @cfg
  def run
    cfg.v ||= 1
    cfg.v ||= 2
    cfg.w &&= 3
    [cfg.v, cfg.w]
  end
end
p App.new.run
def f(app)
  app.cfg.w ||= :x
  app.cfg.w &&= :y
  app.cfg.w
end
p f(App.new)
