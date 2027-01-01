# RuBEAM: the variants, as classes (see theme.after.rb). What they take from the theme is set by now.
module Rouge
  module Themes
    class Gruvbox
      class Light < Gruvbox
        name "gruvbox.light"
        set_mode! :light
      end
    end
  end
end
