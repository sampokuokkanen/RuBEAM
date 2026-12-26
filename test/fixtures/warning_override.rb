# Warning.warn replaced by one that takes the message alone
module Warning
  def self.warn(message)
    message.start_with?("A") ? print(message.upcase) : print("other: ", message)
  end
end
warn "A warning", category: :experimental
warn "b"
