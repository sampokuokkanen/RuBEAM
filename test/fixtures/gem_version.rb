v = ->(s) { Gem::Version.new(s) }
p v["3.1"] < v["3.1.1"], v["3.0"] == v["3.0.0"], v["8.2.0.alpha"] < v["8.2.0"], v["10.0"] > v["9.9"]
p [v["1.10"], v["1.9"], v["1.9.rc1"]].sort.map(&:to_s), v["1.2.b1"].prerelease?, v["1.2"].segments
