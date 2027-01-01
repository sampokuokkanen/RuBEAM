# A # after a quote in a plain value, and after quoted ones
require "yaml"
p YAML.load("a: foo \"bar\\\" # comment\n"), YAML.load("a: \"x \\\" # y\" # c\n"), YAML.load("a: it's # c\nb: 'x # y' # z\n")
p YAML.load(%(- "a # b" # c\n- 'd # e' # f\n- g "h # i\n- k: "l # m" # n\n- [ "o # p", 'q # r' ] # s\n- &x "w # x" # y\n- z 'a\n))
p YAML.load("--- 'x # y' # z\n"), YAML.load("--- \"x # y\"\n")
