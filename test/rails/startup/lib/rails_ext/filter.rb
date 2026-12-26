# (a class of the library's, defined when that has loaded; and a mix of what
# reopens a class and what only runs)
ActiveSupport.on_load(:action_controller_base) do
  class ActionController::Base::Filter
    def initialize(text) = @text = text
    def apply = "[#{@text}]"
  end

  def filtered(text) = LoudFilter.new(text).apply
  Rails.application.config.x.filter = "filter"
end
