# a gem with pages of its own, as an engine has them
class NoticesController < ActionController::Base
  self.view_paths = [File.expand_path("../app/views", __dir__)]
  layout "notices"
end
