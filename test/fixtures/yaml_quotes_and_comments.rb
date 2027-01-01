# A # after a quote in a plain value, and after quoted ones
require "yaml"
p YAML.load("a: foo \"bar\\\" # comment\n"), YAML.load("a: \"x \\\" # y\" # c\n"), YAML.load("a: it's # c\nb: 'x # y' # z\n")
p YAML.load(%(- "a # b" # c\n- 'd # e' # f\n- g "h # i\n- k: "l # m" # n\n- [ "o # p", 'q # r' ] # s\n- &x "w # x" # y\n- z 'a\n))
p YAML.load("--- 'x # y' # z\n"), YAML.load("--- \"x # y\"\n")
# a quote after a comma: of the plain value, or a new one where there are brackets, also in the lines that follow
["a: b, 'c # d", "a: b, \"c # d", "- b, 'c # d", "k, 'l: v # w", "a: b - 'c # d", "a: b !c 'd # e", "a: b [ 'c # d", "a: [b, 'c # d'] # e",
 "a: {k: 'c # d', \"l\":'e # f'} # g", "a: [x,\n  y, 'z # w', # v\n  \"u # t\"]\nb: c, 'd # e", "'k # l': 'm # n' # o",
 "- - 'x # y' # z\n  - [{a: 'b # c'}, 'd'] # e", "it's: 'x # y' # z"].each { |t| p((YAML.load(t) rescue "error")) }
# a space before a key's colon
p YAML.load('{"a" :"x # y"}'), YAML.load('{"a":"x # y"}'), YAML.load("{'a' : 'x # y', b: 'c # d'} # e")
