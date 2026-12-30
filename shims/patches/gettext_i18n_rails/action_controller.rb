# RuBEAM: the gem reopens the class in a lambda that an on_load hook calls. Classes are
# compiled with the program, so it's a module here, included by the hook.
module GettextI18nRails
  module ControllerLocale
    def set_gettext_locale
      requested_locale = params[:locale] || session[:locale] || cookies[:locale] || request.env["HTTP_ACCEPT_LANGUAGE"] || I18n.default_locale
      locale = FastGettext.set_locale(requested_locale)
      session[:locale] = locale
      I18n.locale = locale # some weird overwriting in action-controller makes this necessary ... see I18nProxy
    end
  end
end

ActiveSupport.on_load(:action_controller_base) do
  include GettextI18nRails::ControllerLocale
end
