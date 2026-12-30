# RuBEAM: `include SnakyHash::Snake.new(key_type: :string)`, by name (see snake.after.rb)
module SnakyHash
  class StringKeyed < Hashie::Mash
    include SnakyHash::StringKeys
  end
end
