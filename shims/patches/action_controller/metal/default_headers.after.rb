# RuBEAM: (without `tap`'s block)
module ActionController
  module DefaultHeaders
    module ClassMethods
      def make_response!(request)
        response = ActionDispatch::Response.create
        response.request = request
        response
      end
    end
  end
end
