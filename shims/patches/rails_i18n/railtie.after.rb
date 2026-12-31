# RuBEAM: the railtie includes this into the backend's class as the program starts, when classes are
# compiled already: included here. (Of a locale without a rule it does what the backend does without it)
I18n::Backend::Simple.include(I18n::Backend::Pluralization)
GettextI18nRails::Backend.include(I18n::Backend::Pluralization) if defined?(GettextI18nRails::Backend)
