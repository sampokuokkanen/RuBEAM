# RuBEAM: without the types loaded by column. Those fill each type as it's first asked, through the
# registry that every type refers to; here a type is a value, and would never see it. The registry is
# loaded whole, as `require "mime/types/full"` has it (loader.after.rb).
module MIME
  class Types
  end
end
