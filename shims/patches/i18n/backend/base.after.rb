
# corundum: `eval(IO.read(file), binding)` can't run; .rb translation files a
# program uses are compiled in and registered here by path (see
# patches/active_support/i18n.after.rb)
module I18n
  module Backend
    module Base
      def self.rb_translations = (@rb_translations ||= {})

      def self.register_rb_translations(path, data)
        table = rb_translations
        table[path] = data
        @rb_translations = table
      end

      protected
        def load_rb(filename)
          data = I18n::Backend::Base.rb_translations[filename.to_s]
          raise I18n::InvalidLocaleData.new(filename, "no compiled translations for #{filename}") unless data
          [data, false]
        end
    end
  end
end
