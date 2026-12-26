# RuBEAM: the class a fixture file's ERB is evaluated in. Rails makes one for
# each file (Class.new in a method, with defs in it), before it knows whether the
# file has any ERB. A file's ERB runs without it: helpers from
# `ActiveRecord::FixtureSet.context_class` aren't there (NameError).
class ActiveRecord::FixtureSet::RenderContext # :nodoc:
  def self.create_subclass = self
  def get_binding = nil
end
