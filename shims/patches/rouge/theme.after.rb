# RuBEAM: a theme's other variant is a class written out (themes/*.after.rb), where Rouge makes one as
# `light!` names it. `mode(:dark)` finds it by name; it's nil until the theme's file is loaded, which
# is when only `light!` and `dark!` ask, and they don't use it.
module Rouge
  module HasModes
    def mode(arg = :absent)
      return @mode if arg == :absent
      return self if @mode == arg

      Theme.find("#{name}.#{arg}")
    end
  end
end
