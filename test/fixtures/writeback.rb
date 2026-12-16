# Value semantics where Ruby code relies on shared references: a change made
# through a reader, a send, or a validator handed self goes back to the owner.

class Errs
  def initialize = (@a = [])
  def add(x) = (@a << x)
  def to_a = @a
end

class Validator
  def validate(rec) = rec.log << :v
  def validate2(rec) = rec.errors.add(:bad)
end

class Model
  def initialize = (@log = [])
  attr_reader :log
  def errors = (@errors ||= Errs.new)
  def run(vs)
    vs.each { |v| v.validate(self); v.validate2(self) }
    self
  end
  def run_send(v, scope) = (v.public_send(scope, self); self)
  def set(k, val)
    setter = :"#{k}="
    public_send(setter, val)
  end
  attr_accessor :name
end

# through a memoizing reader, at top level and in a method
m = Model.new
m.errors.add(:x)
p m.errors.to_a
def add_y(r) = r.errors.add(:y)
add_y(m)
p m.errors.to_a

# a validator that is handed self
m = Model.new
m.run([Validator.new])
p m.log, m.errors.to_a

# send / public_send: the target may update its arguments and the receiver
m = Model.new
m.run_send(Validator.new, :validate)
p m.log
r = Model.new
Validator.new.send(:validate, r)
p r.log
m.set(:name, "Ann")
p m.name

# class-level state through a reader: element written back with []=
class Registry
  def self.table = (@table ||= Hash.new { |h, k| h[k] = [] })
  def self.table=(t)
    @table = t
  end
  def self.add(k, x) = (table[k.to_sym] << x)
end
Registry.add("a", 1)
Registry.add(:a, 2)
p Registry.table

# a parameter default that assigns another local
def attribute(name, default: (no_default = true), **opts)
  [name, default, no_default]
end
p attribute(:a), attribute(:b, default: 5)
def opt(x = (none = true)) = [x, none]
p opt, opt(2)

# procs made outside an instance method, run with instance_exec
class Ctx
  L = -> { @v * 2 }
  P = proc { |x| [@v, x] }
  def initialize = (@v = 21)
  def run = [instance_exec(&L), instance_exec(1, &P)]
end
p Ctx.new.run
