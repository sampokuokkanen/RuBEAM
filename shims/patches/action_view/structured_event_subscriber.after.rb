# RuBEAM: see active_support/structured_event_subscriber.after.rb.
module ActionView
  class StructuredEventSubscriber
    EMITS = {
      "render_template.action_view" => "action_view.render_template",
      "render_partial.action_view" => "action_view.render_partial",
      "render_layout.action_view" => "action_view.render_layout",
      "render_collection.action_view" => "action_view.render_collection"
    }.freeze
    EMITS_BY = self

    class Start
      def __unheard?(_name) = !ActiveSupport.event_reporter.emitting?("action_view.render_start") # :nodoc:
    end
  end
end
