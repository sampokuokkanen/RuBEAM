# rubeam: a file is read, with its plural rule, when its repository is made. The gem reads it when its
# language is first asked for: here each request would, as it has a copy of the repository.
module FastGettext
  module TranslationRepository
    class Mo
      protected
        def find_and_store_files(name, options)
          find_files_in_locale_folders(File.join('LC_MESSAGES', "#{name}.mo"), options[:path]) do |_locale, file|
            __read(MoFile.new(file, eager_load: true))
          end
        end

        def __read(file)
          file.pluralisation_rule
          file
        end
    end
  end
end
