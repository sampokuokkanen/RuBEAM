# RuBEAM: no `def` inside a method. A parser is a module that includes Raabro: its
# `included` is defined here, where `make_includable` would define it.
module Raabro
  module ModuleMethods
    def make_includable = nil
  end

  def self.included(target)
    target.extend(::Raabro::ModuleMethods)
    target.extend(target)
  end
end
