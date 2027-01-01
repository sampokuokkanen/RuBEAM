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
# the path's variable assigned in a condition, and a constant that both branches have
module Kit
  class BaseA; end
  class BaseB; end
  path = File.expand_path("autoload_in_condition/adapter_a", __dir__)
  if true
    path = File.expand_path("autoload_in_condition/adapter_b", __dir__)
  end
  if true
    autoload :Adapter, path
  else
    autoload :Adapter, File.expand_path("autoload_in_condition/adapter_a", __dir__)
  end
end
p Kit::Adapter.superclass, Kit::Adapter.label
# a branch that never runs, and one chosen by the environment, which the program has set since
module Kit
  path = File.expand_path("autoload_in_condition/late", __dir__)
  if ENV["HOME"]
    path = "nowhere" if false
  end
  autoload :Late, path
  ENV["RUBEAM_TEST_NOT_SET"] = nil
  if ENV["RUBEAM_TEST_NOT_SET"] == "1"
    autoload :Chosen, "nowhere"
    CHOSEN = 1
  else
    autoload :Chosen, File.expand_path("autoload_in_condition/chosen", __dir__)
    CHOSEN = 2
  end
end
p Kit::Late.at, Kit::Chosen.at, Kit::CHOSEN
