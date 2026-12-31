# RuBEAM: the variants, as classes (see theme.after.rb). What they take from the theme is set by now.
module Rouge
  module Themes
    class Base16
      class Dark < Base16
        name "base16.dark"
        set_mode! :dark
      end

      class SolarizedDark < Solarized
        name "base16.solarized.dark"
        set_mode! :dark
      end

      class MonokaiLight < Monokai
        name "base16.monokai.light"
        set_mode! :light
      end
    end
  end
end
