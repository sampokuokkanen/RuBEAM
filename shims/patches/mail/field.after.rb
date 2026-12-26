# RuBEAM: a field is changed through the header that holds it
# (`header[:content_type].parameters["charset"] = "UTF-8"`)
require "rubeam/holder"

module Mail
  class Field
    include RuBEAM::Holder

    # `header[:content_type].parameters["x"] = "y"`: the changed parameters go
    # back to the field inside, whose method_missing would take `parameters=`
    # for a parameter of that name
    def parameters = field.parameters
    def __back_parameters=(parameters)
      field.__send__(:parameters=, parameters)
    end
  end
end

# RuBEAM: a header's class is found by a name made at run time
# (`Mail.const_get("ToField")`), where Ruby's autoload loads it: loaded here.
require "mail/fields/bcc_field"
require "mail/fields/cc_field"
require "mail/fields/comments_field"
require "mail/fields/content_description_field"
require "mail/fields/content_disposition_field"
require "mail/fields/content_id_field"
require "mail/fields/content_location_field"
require "mail/fields/content_transfer_encoding_field"
require "mail/fields/content_type_field"
require "mail/fields/date_field"
require "mail/fields/from_field"
require "mail/fields/in_reply_to_field"
require "mail/fields/keywords_field"
require "mail/fields/message_id_field"
require "mail/fields/mime_version_field"
require "mail/fields/optional_field"
require "mail/fields/received_field"
require "mail/fields/references_field"
require "mail/fields/reply_to_field"
require "mail/fields/resent_bcc_field"
require "mail/fields/resent_cc_field"
require "mail/fields/resent_date_field"
require "mail/fields/resent_from_field"
require "mail/fields/resent_message_id_field"
require "mail/fields/resent_sender_field"
require "mail/fields/resent_to_field"
require "mail/fields/return_path_field"
require "mail/fields/sender_field"
require "mail/fields/subject_field"
require "mail/fields/to_field"
