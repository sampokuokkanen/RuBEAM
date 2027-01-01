# RuBEAM: activerecord-precompiled's settings only. What the gem does is for CRuby: it rewrites the app's
# queries at deploy time into calls on the sqlite3 gem's handle, and listens to `scope` for that. A program
# compiled here runs Active Record's own queries. (Source it has rewritten names constants of
# ActiveRecordPrecompiled::Sites, which aren't here: compile the source as it was.)
# frozen_string_literal: true

require "active_record"
require "active_record_precompiled/version"

module ActiveRecordPrecompiled
  class << self
    attr_writer :enabled, :active_record_events

    def enabled? = @enabled != false
    def active_record_events? = @active_record_events != false
  end
end
