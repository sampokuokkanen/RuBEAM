
# rubeam: a .rb file of translations is one that I18n evals, which can't run here: Rails' own, locale/en.rb, is compiled in
module I18n
  module Backend
    module Base
      def self.compiled_translations = @compiled_translations
      def self.compiled_translations=(files)
        @compiled_translations = files
      end

      protected
        def load_rb(filename)
          data = I18n::Backend::Base.compiled_translations[filename.to_s] || __native__(:Startup, :block, filename.to_s)&.call
          raise I18n::InvalidLocaleData.new(filename, "RuBEAM can't eval a .rb file of translations: write it as YAML, or have it in the application's config/locales, which is compiled in") unless data
          [data, false]
        end
    end
  end
end

I18n::Backend::Base.compiled_translations = { File.expand_path("locale/en.rb", __dir__) =>
{
  en: {
    number: {
      nth: {
        ordinals: lambda do |_key, options|
          number = options[:number]
          case number
          when 1; "st"
          when 2; "nd"
          when 3; "rd"
          when 4, 5, 6, 7, 8, 9, 10, 11, 12, 13; "th"
          else
            num_modulo = number.to_i.abs % 100
            num_modulo %= 10 if num_modulo > 13
            case num_modulo
            when 1; "st"
            when 2; "nd"
            when 3; "rd"
            else    "th"
            end
          end
        end,

        ordinalized: lambda do |_key, options|
          number = options[:number]
          "#{number}#{ActiveSupport::Inflector.ordinal(number)}"
        end
      }
    }
  }
}
}
