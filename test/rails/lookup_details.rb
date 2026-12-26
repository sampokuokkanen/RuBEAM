# A LookupContext's default details (locale, formats, variants, handlers)
# follow the locale and the settings as they change, from request to request.
require "action_controller"
require "action_view"

module Rails
  class Railtie; end
end

I18n.available_locales = [:en, :fi]
# (an autoloaded class first used inside a method is mentioned at the top
# level first: docs/limits.md)
ActionView::LookupContext

def details = ActionView::LookupContext.new([]).then { |c| [c.locale, c.instance_variable_get(:@details)[:locale], c.formats, c.variants, c.handlers.sort] }
def show(label) = puts("#{label}: #{details.inspect}")

show "default"
I18n.with_locale(:fi) { show "fi" }
show "en again"

I18n.default_locale = :fi
show "default locale fi"
I18n.default_locale = :en
show "default locale en"

# the locales searched, with fallbacks: a table set, then changed in place
require "i18n/backend/fallbacks"
I18n::Backend::Simple.include(I18n::Backend::Fallbacks)
I18n.available_locales = [:en, :fi, :sv, :de]
I18n.fallbacks = I18n::Locale::Fallbacks.new({ fi: [:sv] })
I18n.with_locale(:fi) { show "fi, falls back to sv" }
I18n.fallbacks.map({ fi: :de })
I18n.with_locale(:fi) { show "fi, then de too" }
I18n.fallbacks.defaults = [:sv]
show "en, defaults sv"
I18n.fallbacks = nil
I18n.fallbacks.defaults = [:en]
show "fallbacks back"

ActionView::Base.default_formats = [:html, :json]
show "two formats"
ActionView::Base.default_formats = nil
show "formats back"

ActionView::Template.register_template_handler(:shout, ->(_template, source) { source.inspect })
show "a handler more"

given = ActionView::LookupContext.new([], { formats: [:text], locale: [:fi] })
puts "given: #{[given.locale, given.formats].inspect}"

set = ActionView::LookupContext.new([])
set.locale = :fi
set.formats = [:json]
puts "set: #{[set.locale, set.formats].inspect}"
show "a new one after"

Thread.new { I18n.locale = :fi; show "thread fi" }.join
show "main after the thread"
