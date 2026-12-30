# frozen_string_literal: true

# RuBEAM: octokit prepends a module it keeps in a local; methods are compiled with the
# program, so the module has a name here.
require "sawyer"

module OctokitSshHref
  def href(options = nil)
    # Temporary workaround for: https://github.com/octokit/octokit.rb/issues/727
    name.to_s == "ssh" ? @href : super
  end
end

Sawyer::Relation.prepend(OctokitSshHref)
