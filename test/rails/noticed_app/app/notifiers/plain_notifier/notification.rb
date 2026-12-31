# (never loaded: the constant is there once the notifier is)
class PlainNotifier
  class Notification < Noticed::Notification
    def message = "not this one"
  end
end
