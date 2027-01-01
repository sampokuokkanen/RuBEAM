# (loaded by the test itself: the class opened again, in a file of the same name as one that Ruby never loads)
class ApplicationNotifier
  class Notification < ::Noticed::Notification
    def added = "#{message}, and more"
  end
end
