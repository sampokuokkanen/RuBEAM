# `require "erb"` for Corundum: ERB::Util's escaping. ERB templates themselves
# compile to Ruby source that's `eval`ed, which Corundum doesn't do (yet: they
# could be compiled ahead of time when the template is a literal).
require "cgi/escape"

class ERB
  module Util
    def self.html_escape(s) = CGI.escapeHTML(s.to_s)
    def self.h(s) = html_escape(s)
    def self.url_encode(s) = s.to_s.b.gsub(/[^a-zA-Z0-9_\-.~]/) { |m| format("%%%02X", m.ord) }
    def self.u(s) = url_encode(s)
    def html_escape(s) = CGI.escapeHTML(s.to_s)
    def h(s) = html_escape(s)
  end

  def self.new(*args) = raise(NotImplementedError, "ERB templates aren't supported yet (they need eval)")
end
