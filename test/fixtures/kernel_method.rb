KM = Kernel.instance_method(:method)
class Page
  def method = "GET"
  def render_in(view, locals: {}) = view
  def show(view) = view
end
m = KM.bind_call(Page.new, :render_in)
p Page.new.method, m.arity, m.name, KM.bind_call(Page.new, :show).arity
p Page.instance_method(:show).bind_call(Page.new, 4)
