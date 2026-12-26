# RuBEAM: Rails computes the superclass when the class loads
# (`ActiveStorage.base_controller_parent.constantize`); a class compiled ahead
# needs it by name. This is the default one, and another raises.
class ActiveStorage::BaseController < ActionController::Base
  unless ActiveStorage.base_controller_parent.to_s.delete_prefix("::") == "ActionController::Base"
    raise NotImplementedError, "config.active_storage.base_controller_parent = #{ActiveStorage.base_controller_parent.inspect}: " \
      "RuBEAM needs the superclass when it compiles. Leave it out, or write ActiveStorage::BaseController yourself"
  end

  include ActiveStorage::SetCurrent

  protect_from_forgery with: :exception

  self.etag_with_template_digest = false
end
