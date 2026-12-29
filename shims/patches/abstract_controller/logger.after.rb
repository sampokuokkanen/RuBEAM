# RuBEAM: a controller's logger is asked for with each render, through the options of its
# class and its superclasses': kept by the class until a setting changes (1.8 us -> 0.1).
module AbstractController
  module Logger
    module ClassMethods
      def __kept_logger # :nodoc:
        kept = __native__(:Facts, :get, :logger, self)
        return kept unless :__missing__ == kept

        __native__(:Facts, :keep, :logger, self, logger)
      end
    end

    def logger
      own = @_config
      own ? own[:logger] : self.class.__kept_logger
    end
  end
end
