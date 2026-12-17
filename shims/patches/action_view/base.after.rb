
# Rails makes a subclass per template cache, to have somewhere to define the
# compiled templates and to drop them all on reload. Classes are closed here and
# nothing reloads: the view class is its own container.
module ActionView
  class Base
    def self.with_empty_template_cache = self
    def self.compiled_method_container = self
    def compiled_method_container = self.class
  end
end
