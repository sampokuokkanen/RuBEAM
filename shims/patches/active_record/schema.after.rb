# RuBEAM: `ActiveRecord::Schema[8.1]`, the first line of a db/schema.rb, is a class Rails
# makes when it's asked for one. The program's classes are those it's compiled with, so
# there's one for each version since 7.1 (for older ones, see migration.after.rb).
module ActiveRecord
  class Schema
    class V7_1 < Migration::Compatibility::V7_1
      include Definition
    end

    class V7_2 < Migration::Compatibility::V7_2
      include Definition
    end

    class V8_0 < Migration::Compatibility::V8_0
      include Definition
    end

    class V8_1 < Migration::Compatibility::V8_1
      include Definition
    end

    class V8_2 < Migration::Compatibility::V8_2
      include Definition
    end

    VERSIONS = {"7.1" => V7_1, "7.2" => V7_2, "8.0" => V8_0, "8.1" => V8_1, "8.2" => V8_2}.freeze
    private_constant :VERSIONS

    # (`find` raises for a version Rails doesn't have)
    def self.[](version)
      VERSIONS[version.to_s] || begin
        Migration::Compatibility.find(version)
        raise NotImplementedError, "a schema written for Rails 7.0 or older (ActiveRecord::Schema[#{version}]) isn't supported by RuBEAM: " \
          "load it with CRuby, or write it for ActiveRecord::Schema[7.1] or later"
      end
    end
  end
end
