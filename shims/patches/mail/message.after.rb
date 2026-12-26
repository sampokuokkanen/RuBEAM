# RuBEAM: a message is built and changed in place, by blocks (`Mail.new { to
# "x" }`), by delivery methods and by observers: one object, shared by its
# copies (see RuBEAM::Holder).
require "rubeam/holder"

module Mail
  class Message
    include RuBEAM::Holder

    # As in the gem, with the field in a variable: a change made through
    # `header[:content_type].parameters` has nowhere to go back to
    def add_charset
      return if body.empty?

      if @defaulted_charset && !body.raw_source.ascii_only? && !attachment?
        warn "Non US-ASCII detected and no charset defined.\nDefaulting to UTF-8, set your own if this is incorrect.\n"
      end
      if @charset
        field = header[:content_type]
        field.parameters["charset"] = @charset
      end
    end

    def add_boundary
      return if body.boundary && boundary

      header["content-type"] = "multipart/mixed" unless header["content-type"]
      field = header["content-type"]
      field.parameters[:boundary] = ContentTypeField.generate_boundary
      body.boundary = boundary
    end
  end
end
