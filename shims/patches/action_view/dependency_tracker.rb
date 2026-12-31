# frozen_string_literal: true

# RuBEAM: Rails' own, but for the tracker of ERB: the one that searches a template's text, whatever
# `config.action_view.render_tracker` says, as a compiled program has no Prism for the other.

require "action_view/path_set"

module ActionView
  class DependencyTracker
    extend ActiveSupport::Autoload

    autoload :ERBTracker
    autoload :RubyTracker
    autoload :WildcardResolver

    @trackers = {}

    def self.find_dependencies(name, template, view_paths = nil) # :nodoc:
      # (RuBEAM: ERB's isn't registered as the class loads, which is before the handlers do)
      tracker = @trackers.fetch(template.handler) { ERBTracker if template.handler == Template.handler_for_extension(:erb) }
      return [] unless tracker

      tracker.call(name, template, view_paths)
    end

    def self.register_tracker(extension, tracker)
      # (RuBEAM: `ActionView.render_tracker = …`, as the program loads: find_dependencies knows it)
      return if extension.to_sym == :erb && (tracker == ERBTracker || tracker == RubyTracker)

      handler = Template.handler_for_extension(extension)
      callable = if tracker.respond_to?(:supports_view_paths?)
        tracker
      else
        ActiveSupport::Ractors.try_shareable_proc { |name, template, _|
          tracker.call(name, template)
        }
      end

      if @trackers.frozen?
        ActionView.deprecator.warn(<<~MSG)
          Registering a dependency tracker after application initialization is deprecated.
          Register trackers from a Railtie or an initializer instead.
          This will raise a FrozenError in Rails 8.3.
        MSG
        @trackers = @trackers.merge(handler => callable).freeze
      else
        @trackers[handler] = callable
      end
    end

    def self.remove_tracker(handler) # :nodoc:
      trackers = @trackers.merge(handler => nil)
      @trackers = @trackers.frozen? ? trackers.freeze : trackers
    end

    def self.eager_load! # :nodoc:
      @trackers.freeze
    end

    def self.share_registry # :nodoc:
      ActiveSupport::Ractors.make_shareable(@trackers)
    end
  end
end
