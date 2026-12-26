# RuBEAM: replaces the gem's file, which needs net/imap (and that, a connection
# and pattern matching, which RuBEAM doesn't have yet). Mail can be sent and
# parsed, not fetched over IMAP.
module Mail
  class IMAP < Retriever
    def initialize(values)
      raise NotImplementedError, "RuBEAM can't fetch mail over IMAP: it has no net/imap yet"
    end
  end
end
