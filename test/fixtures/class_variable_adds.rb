# Adds to what a class variable holds, one or more at a time
class Log
  @@l = []
  @@s = +""
  @@h = {a: [], b: [1]}
  def self.go = (@@l << 1 << 2; @@l.push(3).concat([4]) << 5; @@l.append(6); @@l.insert(0, 0); @@l)
  def self.str(x) = (@@s << "a" << x.to_s << "b"; @@s.dup)
  def self.el = (@@h[:a] << 1 << 2; @@h[:a].push(3) << 4 << 5; @@h.dup)
  def self.or = ((@@z ||= []) << 1 << 2; (@@z ||= []) << 3; (@@h[:q] ||= []) << 1 << 2; [@@z, @@h[:q]])
  def self.read = (@@l.push.size + (@@l + [1] << 2).size)
end
p Log.go, Log.str(1), Log.str(2), Log.el, Log.or, Log.read

# arguments that change the variable, or raise
class Busy
  @@list = []
  def self.add(x) = @@list << x
  def self.three(x) = @@list << x << add(:inner).size
  def self.one = @@list << add(:one).size
  def self.thr = (@@list << 1 << Thread.new { add(:t).size }.value; @@list)
  def self.exc = @@list << :e << (raise "boom")
  def self.shift = @@list << 3 << @@list.shift
  def self.l = @@list
end
Busy.three(3)
p Busy.l
Busy.one
p Busy.l
p Busy.thr
begin; Busy.exc; rescue => e; p e.message; end
p Busy.l
Busy.shift
p Busy.l

# keys and arguments in turn
class Turn
  @@rows = []
  @@by = {}
  @@h = { a: [], b: [] }
  def initialize = @n = 0
  def next_id = @n += 1
  def row = @@rows.push(@n, next_id)
  def idx = @@by[@n] = next_id
  def store = @@by.store(@n, next_id)
  def key(ks) = @@h[ks.shift] << ks.shift
  def out = [@@rows, @@by, @@h]
end
t = Turn.new
t.row
t.idx
t.store
t.key([:a, :b])
p t.out
