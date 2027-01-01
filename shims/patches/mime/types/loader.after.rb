# RuBEAM: always the whole registry (see _columnar.rb)
class MIME::Types::Loader
  def load(options = {columnar: true})
    load_json
  end
end
