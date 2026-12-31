module Outer
  class New; def hi = "hi"; end
end
Old = Outer::New
Object.deprecate_constant :Old
Older = Outer::New
Object.send(:deprecate_constant, :Older)
module Outer
  Gone = 1
  deprecate_constant :Gone
end
Outer.deprecate_constant :Gone
p Old.new.hi, Outer::Gone
begin
  Object.deprecate_constant :Nowhere
rescue NameError => e
  puts e.message
end
