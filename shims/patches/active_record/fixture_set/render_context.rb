# Corundum: the class a fixture file's ERB is evaluated in. Rails makes one for
# each file (Class.new in a method, with defs in it), before it knows whether the
# file has any ERB. Few have; one that does raises in ERB.new, which needs eval.
class ActiveRecord::FixtureSet::RenderContext # :nodoc:
  def self.create_subclass = self
  def get_binding = nil
end
