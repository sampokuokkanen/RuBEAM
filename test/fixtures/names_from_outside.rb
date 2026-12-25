# Names that come from outside the program (a request's params): asking about
# them answers as CRuby does, and makes nothing that lasts (atoms, cache rows)
class Thing
  attr_reader :a
  def initialize = @a = 1
  def known = :known
end

t = Thing.new
p t.instance_variable_get("@zq_never_set_1")
p t.instance_variable_get("@a")
p t.instance_variable_defined?("@zq_never_set_2")
p t.instance_variable_defined?("@a")
begin
  t.remove_instance_variable("@zq_never_set_3")
rescue NameError => e
  puts "NameError: #{e.message[0, 42]}"
end
p t.respond_to?("zq_never_defined_1")
p t.respond_to?("known")
p Thing.respond_to?("zq_never_defined_2")
p Thing.method_defined?("zq_never_defined_3")
p Thing.instance_variable_get("@zq_never_set_4")
p Thing.instance_variable_defined?("@zq_never_set_5")
begin
  t.public_send("zq_never_defined_6")
rescue NoMethodError => e
  puts "NoMethodError: #{e.name}"
end

# missed first, then defined at run time: found
name = "zq_defined_later"
p t.respond_to?(name)
Thing.define_method(name) { 42 }
p t.respond_to?(name)
p t.public_send(name)
t.instance_variable_set("@zq_set_later", 7)
p t.instance_variable_get("@zq_set_later")
p t.instance_variable_defined?("@zq_set_later")
