require "yaml"
p YAML.load_stream("a: 1\n---\n- 2\n...\n--- 3\n"), YAML.load("--- x\n"), YAML.load("# c\na: '#b' # d\nc: 'd'# e\nf: g#h\n")
p YAML.load("a: |\n  x # y\n\n  z\nb: >-\n  one\n  two\nc: 1\n"), YAML.load_stream("---\n---\na: 1\n"), YAML.load_stream("a: 1\n...\n")
text = 5000.times.map { |i| "k#{i}:\n  - n: #{i}\n    s: 'v #{i}'\n  - [1, #{i}]\n" }.join
loaded = YAML.load(text)
p loaded.size, loaded["k4999"], loaded.values.sum { |a, _| a["n"] }
p YAML.load("k: \"a\\\"#b\" # c\nl: 'it''s #1' # c\nm: \"a\\\\\"# c\nn: ['#', \"\\\"#\"]\n")
