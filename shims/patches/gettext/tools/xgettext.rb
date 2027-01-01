# rubeam: xgettext collects the texts of a program's source, with parsers of Ruby (Ripper) that a compiled
# program has no use for. An application's texts are collected on CRuby (`rake gettext:find`).
require "gettext"
require "gettext/po"

module GetText
  module Tools
    class XGetText
      def self.run(*)
        raise NotImplementedError, "xgettext reads Ruby source with Ripper: run it (rake gettext:find) on CRuby"
      end

      # (gettext_i18n_rails and others add theirs as they load)
      def self.add_parser(parser) = nil
    end
  end
end
