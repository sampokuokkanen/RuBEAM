# RuBEAM: `ActiveRecord::Schema[8.1]`, the first line of a db/schema.rb, is a class Rails
# makes when it's asked for one. The program's classes are those it's compiled with, so
# there's one for each version Rails knows.
module ActiveRecord
  class Schema
    class V4_2 < Migration::Compatibility::V4_2
      include Definition
    end

    class V5_0 < Migration::Compatibility::V5_0
      include Definition
    end

    class V5_1 < Migration::Compatibility::V5_1
      include Definition
    end

    class V5_2 < Migration::Compatibility::V5_2
      include Definition
    end

    class V6_0 < Migration::Compatibility::V6_0
      include Definition
    end

    class V6_1 < Migration::Compatibility::V6_1
      include Definition
    end

    class V7_0 < Migration::Compatibility::V7_0
      include Definition
    end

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

    VERSIONS = {"4.2" => V4_2, "5.0" => V5_0, "5.1" => V5_1, "5.2" => V5_2, "6.0" => V6_0, "6.1" => V6_1, "7.0" => V7_0, "7.1" => V7_1, "7.2" => V7_2, "8.0" => V8_0, "8.1" => V8_1, "8.2" => V8_2}.freeze
    private_constant :VERSIONS

    # (`find` raises for a version Rails doesn't have)
    def self.[](version) = VERSIONS[version.to_s] || Migration::Compatibility.find(version)
  end
end
