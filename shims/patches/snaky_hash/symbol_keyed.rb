# RuBEAM: `include SnakyHash::Snake.new(key_type: :symbol)`, by name (see snake.after.rb)
module SnakyHash
  class SymbolKeyed < Hashie::Mash
    include SnakyHash::SymbolKeys
  end
end
