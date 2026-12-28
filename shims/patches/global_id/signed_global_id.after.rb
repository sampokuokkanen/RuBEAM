# RuBEAM: to_s keeps what it made in the object; here it's called on copies, whose
# change would be lost: the text is made each time.
class SignedGlobalID
  def to_s
    verifier = @verifier
    verifier.generate(@uri.to_s, purpose: purpose, expires_at: expires_at)
  end
  alias to_param to_s
end
