# RuBEAM: `header[:content_disposition].parameters["x"] = "y"` changes a copy of the
# parameters, which is stored back with this.
module Mail
  class ContentDispositionField
    def parameters=(parameters)
      @parameters = parameters
    end
  end
end
