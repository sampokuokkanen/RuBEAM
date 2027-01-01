# RuBEAM: the delegates are the class's own methods, not a module's made as the program runs.
# One the class has already stays: it would hide the module's.
module Uber
  module Delegates
    def delegates(model, *names)
      names.each do |name|
        next if method_defined?(name) || private_method_defined?(name)
        class_eval("def #{name}(...) = #{model}.#{name}(...)", __FILE__, __LINE__)
      end
    end
  end
end
