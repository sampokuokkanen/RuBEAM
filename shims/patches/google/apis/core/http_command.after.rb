# RuBEAM: the gem writes responses to the debug log through PP printers of its own, which
# leave secrets out (Cloud KMS, Secret Manager). RuBEAM has no PP printers, and `inspect`
# would log the secrets, so the log names the object's class only.
module Google
  module Apis
    module Core
      class HttpCommand
        def safe_pretty_representation(obj) = "#<#{obj.class.name}> (contents aren't logged in RuBEAM)\n"
        def safe_single_line_representation(obj) = "#<#{obj.class.name}> (contents aren't logged in RuBEAM)"
        private :safe_pretty_representation, :safe_single_line_representation
      end
    end
  end
end
