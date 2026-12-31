# rubeam: a number's format is worked out from the defaults, the locale's translations and the call's
# options, each time: 25 of the 52 us of number_to_currency. It's kept until the translations
# change, for the options a program uses. And a plain number is written natively (RuBEAM.Native.Number),
# where BigDecimal took 20 us. Rails does all the rest: strings, other ways to round, significant
# digits, patterns, formats that aren't plain text.
module ActiveSupport
  module NumberHelper
    class NumberConverter
      # what isn't the converter's own way of writing it
      KEPT_FORMATS = 500

      alias_method :__rails_execute, :execute

      def execute
        if @options.nil? && (number.is_a?(Integer) || number.is_a?(Float) || number.instance_of?(BigDecimal))
          text = __written
          return text if text
        end
        __rails_execute
      end

      private
        # (the converters whose numbers it can write have one)
        def __written = nil

        # {format, negative_format, unit, precision, separator, delimiter} as an Array, or false
        def __format
          backend = I18n.backend
          return unless __known_backend?(backend) && version = backend.translations_version

          locale = opts[:locale] || I18n.locale
          key = [namespace, self.class.name, locale, opts, (I18n.fallbacks[locale] if I18n.respond_to?(:fallbacks))]
          kept = __native__(:Memo, :get_few, :number_format, version, key)
          return kept unless kept == :__missing__

          return unless __plain_translations?(backend, locale)
          __native__(:Memo, :put_few, :number_format, version, key, __plain_format, KEPT_FORMATS)
        end

        # (config.i18n.fallbacks = true gives the second)
        def __known_backend?(backend)
          backend.instance_of?(I18n::Backend::Simple) ||
            (defined?(I18n::Backend::SimpleWithFallbacks) && backend.instance_of?(I18n::Backend::SimpleWithFallbacks))
        end

        # Hashes, or not there: a Proc may answer something else each time, and a Symbol lead to one
        def __plain_translations?(backend, locale)
          locales = I18n.respond_to?(:fallbacks) ? I18n.fallbacks[locale] : [locale]
          keys = [:"number.format", :"number.precision.format"]
          keys << :"number.#{namespace}.format" if namespace
          locales.all? { |l| keys.all? { |k| (found = backend.send(:lookup, l, k)).nil? || found.is_a?(Hash) } }
        end

        def __plain_format
          own = options
          rounded = instance_of?(NumberToRoundedConverter) ? own : NumberToRoundedConverter.new(0, own, resolved: true).send(:options)
          precision, separator, delimiter = rounded.values_at(:precision, :separator, :delimiter)
          separator, delimiter = __plain_text(separator), __plain_text(delimiter)
          return false unless Integer === precision && precision.between?(0, 100) && separator.instance_of?(String)
          return false unless delimiter.nil? || delimiter.instance_of?(String)
          return false if rounded[:significant] || rounded[:strip_insignificant_zeros] || rounded[:delimiter_pattern]
          # (Rails' own locale file says "default")
          return false unless [:default, "default"].include?(rounded.fetch(:round_mode, :default))

          [__plain_text(own[:format]), __plain_text(own[:negative_format]), __plain_text(own[:unit]), precision, separator, delimiter]
        end

        # (the views' helpers escape the texts they're given, into SafeBuffers; what's made of them is a String)
        def __plain_text(text) = text.instance_of?(SafeBuffer) ? text.to_str : text
    end
  end
end
