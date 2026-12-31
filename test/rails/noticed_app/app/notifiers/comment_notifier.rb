class CommentNotifier < ApplicationNotifier
  LIMIT = 12
  deliver_by :print, class: "ApplicationNotifier::Printed", as: "mail", mark: -> { "#{params[:text].size} long" } do |config|
    config.if = -> { recipient.name != "Quiet" }
  end
  required_param :text
  recipients -> { Person.where(name: %w[Ann Quiet]).order(:id) }

  notification_methods do
    def message = "#{super} new: #{params[:text].first(LIMIT)}"
    def url = post_path(record)
  end
end
