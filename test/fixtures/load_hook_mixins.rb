# modules that initializers' load hooks include (ActiveSupport.on_load's way)
module Hooks
  BLOCKS = {}
  def self.on_load(name, &block)
    BLOCKS[name] = block
  end
  def self.run_load_hooks(name, base)
    base.class_eval(&BLOCKS[name]) if BLOCKS[name]
  end
end
module Lib
  module Ext
    def ext = "Lib::Ext of #{self.class}"
  end
  module Cont
    def cont = "cont"
  end
  class Engine
    def self.initializer(name) = yield
    initializer "x" do
      Hooks.on_load(:base) { include Ext }
      Hooks.on_load(:part) { include Cont }
    end
  end
end
module Rec
  module Ext; end
  class Base
    Hooks.run_load_hooks(:base, self)
  end
  module Part
    Hooks.run_load_hooks(:part, self)
  end
end
class Item < Rec::Base
  include Rec::Part
end
p Item.new.ext, Item.new.cont
