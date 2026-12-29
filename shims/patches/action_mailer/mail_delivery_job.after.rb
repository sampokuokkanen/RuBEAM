# RuBEAM: a mail's own arguments are an array in `args:`, whose last Hash Ruby marks when
# it was passed as keywords. Which it was isn't known here (see active_job/base.after.rb),
# so one with symbol keys only is taken for them, as `mail_method(*args)` takes it.
class ActionMailer::MailDeliveryJob
  private
    def serialize_arguments(arguments)
      serialized = super
      options = serialized.last
      mail = options.is_a?(Hash) && options["args"]
      last = mail && mail.last
      return serialized unless last.is_a?(Hash) && last["_aj_symbol_keys"] && last["_aj_symbol_keys"].any? && last["_aj_symbol_keys"].size == last.size - 1

      [*serialized[0...-1], options.merge("args" => ActiveJob::Arguments.__mark_keywords(mail))]
    end
end
