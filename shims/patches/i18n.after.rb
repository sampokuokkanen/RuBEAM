# gem: i18n
# RuBEAM: i18n 1.15 sets the locale (the backend, …) with `writable_config.locale = v`,
# where 1.14 has `config.locale = v`. The changed config is a value: it's stored
# through the writer of the reader's name, which `config` has and this one hadn't.
module I18n
  module Base
    def writable_config=(value)
      self.config = value
    end
  end
end
