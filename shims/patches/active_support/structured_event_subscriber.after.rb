# RuBEAM: a structured subscriber turns an event into one for the event
# reporter. Rails asks whether any reporter subscriber would take that one
# (`emitting?`, or in notify) once the event is built and its handler runs:
# about 140 µs of a 630 µs page, for events that go nowhere. Fanout#groups_for
# (notifications/fanout.after.rb) asks it before. `silenced?`, and so
# `listening?`, answer as in Rails. The answer is from when the event starts: a
# logger given a lower level inside an action logs from the next event on.
# EMITS has, by notification, the name of the reporter event its handler makes;
# a notification that isn't in it is always handled. EMITS_BY is the class whose handlers
# those are: one that inherits it may have its own, and is always asked.
module ActiveSupport
  class StructuredEventSubscriber
    EMITS = {}.freeze
    EMITS_BY = self

    def __unheard?(event) # :nodoc:
      name = self.class::EMITS[event]
      name && self.class == self.class::EMITS_BY ? !ActiveSupport.event_reporter.emitting?(name) : false
    end
  end
end
