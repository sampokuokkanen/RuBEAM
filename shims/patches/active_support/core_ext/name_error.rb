# frozen_string_literal: true

# Corundum: activesupport 8.1.4.1's core_ext/name_error.rb (MIT), with
# Module#name called directly (no UnboundMethod#bind_call).
class NameError
  # (Corundum's NameError keeps only its message: the receiver isn't known, and
  # the name is the message's last constant or method)
  def receiver = raise(ArgumentError, "no receiver is available")

  def name
    m = message.match(/(?:uninitialized constant (?:\S*::)?|undefined (?:local variable or )?method ')(\w+[?!=]?)/)
    m && m[1].to_sym
  end

  # Extract the name of the missing constant from the exception message.
  def missing_name
    message = respond_to?(:original_message) ? original_message : self.message
    return unless message.start_with?("uninitialized constant ")

    receiver = begin
      self.receiver
    rescue ArgumentError
      nil
    end

    if receiver == Object
      name.to_s
    elsif receiver
      "#{receiver.name}::#{self.name}"
    elsif (match = message.match(/((::)?([A-Z]\w*)(::[A-Z]\w*)*)$/))
      match[1]
    end
  end

  # Was this exception raised because the given name was missing?
  def missing_name?(name)
    if name.is_a? Symbol
      self.name == name
    else
      missing_name == name.to_s
    end
  end
end
