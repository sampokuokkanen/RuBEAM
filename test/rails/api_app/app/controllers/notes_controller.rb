class NotesController < ActionController::API
  helper_method :shout

  def index = render(plain: "#{shout("notes")} #{self.class._helper_methods.inspect}")

  private
    def shout(text) = "#{text.upcase}!"
end
