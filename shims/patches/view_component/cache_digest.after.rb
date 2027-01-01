# RuBEAM: install! prepends these as the program starts, when classes are compiled already: prepended here
ActionView::DependencyTracker.singleton_class.prepend(ViewComponent::CacheDigest::DependencyTracking)
ActionView::Digestor.singleton_class.prepend(ViewComponent::CacheDigest::DigestorLookup)

# RuBEAM: a compiled program has no Prism to parse a component's source with. What its digest depends on is found in
# the text: each constant that names a component (in a comment too: one too many changes the digest more often than it
# needs to, and none is missed), and the partials that Rails' own tracker, which reads text as well, finds in ERB.
module ViewComponent
  module CacheDigest
    CONSTANT_IN_TEXT = /(?<![\w:.])(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*/
    NAMESPACE_IN_TEXT = /^\s*(?:class|module)\s+((?:::)?[A-Z]\w*(?:::[A-Z]\w*)*)/
    ScannedText = Struct.new(:source)

    class << self
      def install! = nil

      def renders_in(source, name, view_paths: nil, nesting: [])
        memoize([:renders_in, source, name, view_paths, nesting]) do
          partials = partials_in_text(source, name, view_paths)
          [component_paths(components_in_text(source, nesting)), partials - unresolved_partials(partials, view_paths)]
        end
      end

      def template_renders_in(source, name, view_paths: nil, &)
        [component_paths(components_in_text(source, [])), unresolved_partials(partials_in_text(source, name, view_paths), view_paths)]
      end

      private

      # (a name in a class's body may be one of that class's own: tried in each that the text opens)
      def components_in_text(source, nesting)
        scopes = source.scan(NAMESPACE_IN_TEXT).flatten.uniq.filter_map { |scope| resolve_constant(scope, nesting) }.grep(Module)
        names = source.scan(CONSTANT_IN_TEXT).uniq
        ([nesting] + scopes.map { |scope| [scope, *nesting] }).flat_map do |scope|
          names.filter_map { |constant_name| constantize_component(constant_name, scope) }
        end.uniq
      end

      def partials_in_text(source, name, view_paths)
        # (Rails' tracker looks in ERB's tags: each `render` with its arguments, a dozen lines of them, in one)
        calls = source.split(/(?=\brender\b)/).drop(1).map { |text| "<% #{text.lines.first(12).join.gsub("%>", "")} %>" }
        return [] if calls.empty?

        ActionView::DependencyTracker::ERBTracker.call(name, ScannedText.new(calls.join("\n")), view_paths).uniq
      end

      # `render BoxComponent.new` reads as a render of "news/new"
      def unresolved_partials(paths, view_paths)
        return [] unless view_paths && paths.any?

        finder = ActionView::LookupContext.new(view_paths, variants: :any, locale: I18n.available_locales)
        paths.reject { |path| path.include?("*") || finder.exists?(path, [], true) }
      end
    end
  end
end
