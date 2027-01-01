# rubeam: files are loaded when the program is compiled, so the Active Model part is loaded with the gem, in an
# application with Active Record, not when that is loaded. One that turns it off is told so. The rest is the gem's (2.4.0).
if defined?(ActiveRecord)
  require "active_model/naming"
  require "active_model/translation"
  require "gettext_i18n_rails/active_model"
end

module GettextI18nRails
  class Railtie < ::Rails::Railtie
    config.gettext_i18n_rails = ActiveSupport::OrderedOptions.new
    config.gettext_i18n_rails.msgmerge = nil
    config.gettext_i18n_rails.msgcat = nil
    config.gettext_i18n_rails.xgettext = nil
    config.gettext_i18n_rails.use_for_active_record_attributes = true
    config.gettext_i18n_rails.auto_reload = Rails.env.development?

    rake_tasks do
      if Gem::Specification.find_all_by_name("gettext", ">= 3.0.2").any?
        require 'gettext_i18n_rails/tasks'
      end
    end

    config.after_initialize do |app|
      if defined?(ActiveRecord) && !app.config.gettext_i18n_rails.use_for_active_record_attributes
        raise NotImplementedError, "config.gettext_i18n_rails.use_for_active_record_attributes = false isn't supported: the gem's " \
          "translations of model and attribute names are compiled in. Leave the setting out"
      end

      # Auto-reload .po and .mo files when they change
      if app.config.gettext_i18n_rails.auto_reload
        po_files = Dir[Rails.root.join("locale/**/*.{po,mo}")]

        reloader = ActiveSupport::FileUpdateChecker.new(po_files) do
          FastGettext.translation_repositories.each_value(&:reload)
          Rails.logger.info "Reloaded gettext translations"
        end

        app.executor.to_run do
          reloader.execute_if_updated
        end
      end
    end
  end
end
