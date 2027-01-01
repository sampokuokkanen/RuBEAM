module Linked
  extend ActiveSupport::Concern
  included do
    include Rails.application.routes.url_helpers
    self.default_url_options = { host: "linked.test" }
  end
  def link = about_url
end
