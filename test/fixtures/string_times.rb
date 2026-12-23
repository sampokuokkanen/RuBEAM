p "ab" * 0, "ab" * 3, "" * 1000, ("abc" * 257).size, ("abc" * 256 == "abc" * 255 + "abc"), ("é" * 1000).size
p ("abc" * 1000)[-4..], ("x" * 300 * 3).size, "ab" * 2.9
[-1, nil].each { |n| begin; "a" * n; rescue => e; p e.class, e.message; end }
