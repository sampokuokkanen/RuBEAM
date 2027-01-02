# RuBEAM: a link of a text and a path is written at once (RuBEAM.Native.View.link). Rails makes a Hash of string keys,
# asks it for what Rails UJS takes, adds the href and hands it to content_tag. A view with its own version of one
# of these methods, a block, and what isn't a plain String or has `method:` or `remote:` go Rails' way.
module ActionView
  module Helpers
    module NavigationHelper
      alias_method :__rails_link_to, :link_to

      def link_to(name = nil, options = nil, html_options = nil, &block)
        if !block && options.instance_of?(String) && __plain_links?
          link = __native__(:View, :link, name, options, html_options)
          return link.html_safe if link
        end
        __rails_link_to(name, options, html_options, &block)
      end

      private
        def __plain_links?
          plain = __native__(:Facts, :get, :plain_links, self, :methods)
          return plain unless :__missing__ == plain

          plain = { url_for: [RoutingUrlFor, UrlHelper], content_tag: [TagHelper], tag_builder: [TagHelper], convert_options_to_data_attributes: [NavigationHelper],
                    url_target: [NavigationHelper], link_to_remote_options?: [NavigationHelper] }.all? { |name, from| from.include?(method(name).owner) } && __plain_tags?
          __native__(:Facts, :keep, :plain_links, self, plain, :methods)
        end

        # An app's own TagBuilder#content_tag_string is in the same class as Rails' and RuBEAM's: what a tag comes to tells
        def __plain_tags?
          tag_builder.content_tag_string("a", "<", { "href" => "/?a&b" }, true) == '<a href="/?a&amp;b">&lt;</a>'
        end
    end
  end
end
