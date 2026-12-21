# frozen_string_literal: true
# Corundum: Rake defines #count in a class-body `begin require "etc" … else`
# when Etc has nprocessors, and otherwise class_evals a string of fallbacks
# (/proc/cpuinfo, sysctl, wmic). Etc (shims/etc.rb) has it here, so this is
# the first branch, without the run-time choice of methods.
require "etc"

module Rake
  class CpuCounter # :nodoc: all
    def self.count
      new.count_with_default
    end

    def count_with_default(default = 4)
      count || default
    rescue StandardError
      default
    end

    def count
      Etc.nprocessors
    end
  end
end
