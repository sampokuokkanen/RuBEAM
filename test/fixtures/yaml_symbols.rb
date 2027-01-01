# load takes symbols, safe_load only those it's given, load_stream anything
require "yaml"
require "date"
require "tempfile"
text = "order:\n  - :year\n  - :month\n:key: 1\n"
p YAML.load(text)
Tempfile.create("symbols.yml") do |f|
  f.write(text)
  f.flush
  p YAML.load_file(f.path), YAML.load_file(f.path, aliases: true), YAML.unsafe_load_file(f.path)
  begin
    YAML.safe_load_file(f.path)
  rescue Psych::DisallowedClass => e
    p e.message
  end
  p YAML.safe_load_file(f.path, permitted_classes: [Symbol])
end
begin
  YAML.load("- 2026-01-02\n")
rescue Psych::DisallowedClass => e
  p e.message
end
begin
  YAML.load(text, permitted_classes: [])
rescue Psych::DisallowedClass => e
  p e.message
end
p YAML.load(text, permitted_classes: [Symbol], permitted_symbols: [:year, :month, :key])
p YAML.load_stream("--- :a\n--- :b\n--- 2026-01-02\n").map(&:to_s)
[[":a", [Symbol], [:a]], [":b", [Symbol], [:a]], [":a", [], [:a]], [":b", [], [:a]], [":b", [Symbol], []], [":b", [], []]].each do |text, classes, symbols|
  p YAML.load(text, permitted_classes: classes, permitted_symbols: symbols)
rescue Psych::DisallowedClass => e
  p e.message
end
