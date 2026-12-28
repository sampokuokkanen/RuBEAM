# RuBEAM: a form's builder learns from the fields its block makes: a file_field
# (a nested builder's too) makes the form multipart, and fields_for counts the
# children it numbers. The block gets the same object the form asks after it.
require "rubeam/holder"

module ActionView
  module Helpers
    class FormBuilder
      include RuBEAM::Holder
    end
  end
end

# RuBEAM: the controller's form builder, asked for by the first form and not by every
# view as it's made (see base.after.rb).
module ActionView
  module Helpers
    module FormHelper
      def default_form_builder
        found = @_default_form_builder
        return found if found

        controller = self.controller
        @_default_form_builder = controller.default_form_builder if controller.respond_to?(:default_form_builder)
      end
    end
  end
end
