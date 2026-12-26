# Warning's categories, Warning.warn replaced, and the warnings Kernel#warn gives it
p Warning[:experimental], Warning[:performance], Warning.categories, Warning.class
Warning[:performance] = true
p Warning[:performance]
Warning[:performance] = false
def message
  yield
rescue => e
  p [e.class, e.message]
end
message { Warning[:nope] }
message { Warning[:nope] = 1 }
message { Warning["deprecated"] }
message { warn "x", category: :nope }
require "ostruct"
p OpenStruct.new(a: 1).a

module Warning
  def self.warn(message, category: nil)
    return super if message.empty?
    print "[#{category.inspect}] #{message}"
  end
end
warn "seen"
warn "one", ["two\n", nil], 3
warn
warn "hidden", category: :performance
warn "shown", category: :experimental
warn "a string", category: "experimental"
p Warning.warn("")
