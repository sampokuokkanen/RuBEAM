# RuBEAM: `split(",").each(&:strip!)` changes the strings in the list, which here are
# copies: each is stripped as it's taken.
module ActionDispatch
  module Http
    module Cache
      module Request
        def if_none_match_etags
          if_none_match ? if_none_match.split(",").map(&:strip) : []
        end
      end
    end
  end
end
