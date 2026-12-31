# RuBEAM: the variants, as classes (see theme.after.rb). What they take from the theme is set by now.
module Rouge
  module Themes
    class Github
      class Dark < Github
        name "github.dark"
        set_mode! :dark
      end
    end
  end
end
