# RuBEAM: install! prepends these as the program starts, when classes are compiled already: prepended here
ActionView::DependencyTracker.singleton_class.prepend(ViewComponent::CacheDigest::DependencyTracking)
ActionView::Digestor.singleton_class.prepend(ViewComponent::CacheDigest::DigestorLookup)

# RuBEAM: a compiled program has no Prism to parse a component's source with. What its digest depends on is found in
# the text: each constant that names a component (in a comment too: one too many changes the digest more often than it
# needs to, and none is missed), and the partials that Rails' own tracker, which reads text as well, finds in ERB.
module ViewComponent
  module CacheDigest
    CONSTANT_IN_TEXT = /(?<![\w:.])(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*/
    NAMESPACE_IN_TEXT = /^([ \t]*)(?:class|module)\s+((?:::)?[A-Z]\w*(?:::[A-Z]\w*)*)/
    # (the word in a path, "shared/render", or in a name isn't a call)
    RENDER_IN_TEXT = /(?<![\w\/"'.:@$-])(?=render(?:_to_string)?\b(?![\w\/:"']))/
    STRING_IN_TEXT = /"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/
    RELATIVE_PARTIAL = "view_component/relative_partial/"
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

      # (a name in a class's body may be one of that class's own: tried in each that the text opens. The indentation says
      # which are still open there; in a text without any, those opened before it are tried too)
      def components_in_text(source, nesting)
        scopes = []
        open = []
        source.scan(NAMESPACE_IN_TEXT) do |indent, name|
          open = open.drop_while { |at, _| at >= indent.size }
          around = open.map(&:last)
          found = [around, scopes].map { |within| resolve_constant(name, within + nesting) }.grep(Module).uniq
          open = [[indent.size, found.first], *open] if found.any?
          scopes = found | scopes
        end
        names = source.scan(CONSTANT_IN_TEXT).uniq
        ([nesting] + scopes.map { |scope| [scope, *nesting] }).flat_map do |scope|
          names.filter_map { |constant_name| constantize_component(constant_name, scope) }
        end.uniq
      end

      def partials_in_text(source, name, view_paths)
        # (Rails' tracker looks in ERB's tags, for `render`: each call with its arguments in one)
        calls = source.split(RENDER_IN_TEXT).grep(/\Arender/).map { |text| "<% #{one_call(text).sub("render_to_string", "render").gsub("%>", "")} %>" }
        return [] if calls.empty?

        ActionView::DependencyTracker::ERBTracker.call(name, ScannedText.new(calls.join("\n")), view_paths).uniq
      end

      # the lines up to the one that closes its brackets
      def one_call(text)
        depth = 0
        lines = text.lines
        last = lines.index do |line|
          code = line.gsub(STRING_IN_TEXT, "").sub(/(?:\A|\s)#(?!\{).*/, "")
          depth += code.count("([{") - code.count(")]}")
          depth <= 0 && !code.match?(/[,\\]\s*\z/)
        end
        lines.first((last || lines.size) + 1).join
      end

      # `render BoxComponent.new` reads as a render of "news/new". (A partial named without its directory is the
      # resolver's to find)
      def unresolved_partials(paths, view_paths)
        return [] unless view_paths && paths.any?

        finder = ActionView::LookupContext.new(view_paths, variants: :any, locale: I18n.available_locales)
        paths.reject { |path| path.include?("*") || path.start_with?(RELATIVE_PARTIAL) || finder.exists?(path, [], true) }
      end
    end
  end
end
