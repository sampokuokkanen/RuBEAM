class H < Hash
  def initialize(par)
    @par = par
    super() { |h, k| @par[k] }
  end
  def get(k) = self[k]
end
h = H.new({ a: 1 })
p h[:a], h.get(:a), h.fetch(:a, :none)
class G < Hash
  def initialize
    super() { |h, k| k.to_s * 2 }
  end
end
p G.new[:ab]
h2 = Hash.new { |h, k| k.to_s * 3 }
p h2[:c]
class O < Hash
  alias_method :_get, :[]
  def [](key) = super(key.to_sym)
end
class I < O
  def initialize(par = nil)
    @par = par
    if @par.kind_of?(O)
      super() { |h, k| @par._get(k) }
    elsif @par
      super() { |h, k| @par[k] }
    else
      super()
    end
  end
end
i = I.new({ a: 1 })
p i[:a], i._get(:a), i.default_proc.nil?
p({ z: 0 }.merge(i), Hash[i])
class Base0
  def paths
    @paths ||= { app: 1 }
  end
  def root=(v)
    @root = paths[:path] = v
  end
end
class Sub0 < Base0
  def paths
    @paths ||= begin
      ps = super
      ps[:log] = 2
      ps
    end
  end
end
s = Sub0.new
s.root = "/x"
p s.paths
