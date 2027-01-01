# rubeam: the parser of .po files (racc's) fills an object that its caller holds too, which is a copy here
module FastGettext
  module TranslationRepository
    class Po
      protected
        def find_and_store_files(name, _options)
          raise NotImplementedError, "FastGettext's type: :po isn't supported on RuBEAM: pack #{name}.po to #{name}.mo (rake gettext:pack), and use type: :mo"
        end
    end
  end
end
