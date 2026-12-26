# OpenStruct: fields by name, by [] and by to_h
require "ostruct"
o = OpenStruct.new(name: "Ann", "age" => 3)
p o, o.name, o[:age], o["age"], o.missing
o.age += 1
o.city = "Turku"
o[:zip] = 20100
o.tags = []
puts o
p o.to_h, o.to_h { |k, v| [k.to_s, v] }
p o.respond_to?(:city), o.respond_to?(:city=), o.respond_to?(:nope)
p o.delete_field(:zip), o.zip, o.delete_field(:zip) { :none }
begin
  o.delete_field(:zip)
rescue NameError => e
  puts e.message
end
begin
  o.nope(1)
rescue NoMethodError => e
  puts e.class
end
p o.each_pair.to_a
o.each_pair { |k, v| print k, "=", v, " " }
puts
p OpenStruct.new(a: 1) == OpenStruct.new(a: 1), OpenStruct.new(a: 1) == OpenStruct.new(a: 2)
p OpenStruct.new(a: { b: [1, 2] }).dig(:a, :b, 1)

# names of Kernel's private methods, and of ActiveSupport's
q = OpenStruct.new(format: "pdf", test: 1, open: true, system: "x", id: 7, type: "t", size: 2, count: 3, select: 4, p: 5)
p q.format, q.test, q.open, q.system, q.id, q.type, q.size, q.count, q.select, q.p

class Settings < OpenStruct
  def full = "#{first} #{last}"
end
s = Settings.new(first: "A", last: "B")
p s.full, s
s.first = "C"
p s.full, s.eql?(Settings.new(first: "C", last: "B")), { s => 1 }[Settings.new(first: "C", last: "B")]
def rename(x)
  x.name = "changed"
  x.name
end
p rename(o)
