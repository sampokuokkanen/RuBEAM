# (kept in no table)
class PingNotifier < Noticed::Ephemeral
  deliver_by :print, class: "ApplicationNotifier::Printed", as: "ping", mark: -> { params[:n] }

  notification_methods do
    def message = "ping #{params[:n]} at #{event.class}"
  end
end
