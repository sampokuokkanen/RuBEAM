# RuBEAM: a number without options has nothing to escape and is a valid one: ActiveSupport writes it, with no block
# and no Hash made for it (number_to_currency: 8.7 us to 3)
module ActionView
  module Helpers
    module NumberHelper
      private
        alias_method :__rails_delegate_number_helper_method, :delegate_number_helper_method

        def delegate_number_helper_method(method, number, options)
          if options.instance_of?(Hash) && options.empty? && (number.is_a?(Integer) || number.is_a?(Float) || number.instance_of?(BigDecimal)) && __plain_numbers?
            return ActiveSupport::NumberHelper.public_send(method, number, options).html_safe
          end
          __rails_delegate_number_helper_method(method, number, options)
        end

        # (a view may have its own of the steps that are left out)
        def __plain_numbers?
          plain = __native__(:Facts, :get, :plain_numbers, self.class, :methods)
          return plain unless :__missing__ == plain

          plain = %i[escape_unsafe_options wrap_with_output_safety_handling valid_float?].all? { |name| NumberHelper.equal?(method(name).owner) }
          __native__(:Facts, :keep, :plain_numbers, self.class, plain, :methods)
        end
    end
  end
end
