
# corundum: a backend named by a string is required at run time in CRuby;
# requires are resolved at compile time here, so a name stays a name until a
# backend module is given (`require "active_support/xml_mini/nokogiri"` and
# `XmlMini.backend = ActiveSupport::XmlMini_Nokogiri`). to_xml needs none.
module ActiveSupport
  module XmlMini
    extend self

    private
      def cast_backend_name_to_module(name)
        name.is_a?(Module) ? name : name.to_s
      end
  end
end
