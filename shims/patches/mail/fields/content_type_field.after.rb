# RuBEAM: `header[:content_type].parameters["x"] = "y"` changes a copy of the
# parameters, which is stored back with this.
module Mail
  class ContentTypeField
    def parameters=(parameters)
      @parameters = parameters
    end
  end
end
