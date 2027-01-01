# autoload inside a condition of a module's body
module Kit
  TEST = [1].any?
  autoload :Base, File.expand_path("autoload_in_condition/base", __dir__)
  if TEST
    autoload :Helpers, File.expand_path("autoload_in_condition/helpers", __dir__)
  end
  unless TEST
    autoload :Other, File.expand_path("autoload_in_condition/other", __dir__)
  else
    autoload :Cases, File.expand_path("autoload_in_condition/cases", __dir__)
  end
end
p Kit::Base.new.hi, Kit::Helpers.hi, Kit::Cases.new.class
