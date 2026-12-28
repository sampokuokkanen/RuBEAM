# RuBEAM: a view gets its controller's instance variables but Rails' own, which are most
# of them: gone through once, not listed, subtracted and read one by one (3 us).
module AbstractController
  module Rendering
    def view_assigns
      __native__(:View, :assigns, self, _protected_ivars)
    end
  end
end
