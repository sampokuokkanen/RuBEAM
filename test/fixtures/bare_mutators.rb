# In a class that extends Array, Hash or String, a method that changes it is
# called without a receiver (the mail gem's FieldList: `insert i, field`)
class Fields < Array
  def put(x) = insert(0, x)
  def add(x)
    push(x)
    append(x + 1)
    unshift(0)
    concat([9, 9])
  end
  def trim
    shift
    pop
    delete(9)
    delete_at(0)
  end
  def odd = delete_if { |x| x.even? }
  def swap(all) = replace(all)
  def each_put(all) = all.each { |x| push(x) }
  def wipe = clear
end

class More < Fields
  def twice(x)
    push(x)
    put(x)
  end
  def shift = "own"
  def own = shift
end

class Opts < Hash
  def set(k, v) = store(k, v)
  def drop_it(k) = delete(k)
end

class Text < String
  def add(s)
    concat(s)
    prepend(">")
  end
end

f = Fields.new
f.put(5)
f.add(6)
p f
f.trim
p f
f.odd
p f
f.swap([1, 2, 3])
f.each_put([4, 5])
p f, f.class
f.wipe
p f

m = More.new
m.twice(3)
p m, m.own, m

o = Opts.new
o.set(:a, 1)
o.set(:b, 2)
p o.drop_it(:a), o

t = Text.new("a")
t.add("b")
puts t
