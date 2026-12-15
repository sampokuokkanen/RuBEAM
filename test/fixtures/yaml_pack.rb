require "yaml"
require "date"
src = <<~Y
  # config
  default: &default
    adapter: postgresql
    pool: 5
    timeout: 5000.5
    host: "localhost" # comment
  development:
    <<: *default
    database: app_dev
    flags: [a, "b c", 3, true, ~]
    opts: {x: 1, y: no}
  list:
    - one
    - two: 2
      three: 3
    - - nested
      - 7
  text: |
    line one
    line two
  folded: >-
    folded
    text
  sym: :ruby
  quoted: 'it''s'
  esc: "tab\thereé"
  empty:
  date: 2024-01-02
Y
h = YAML.load(src, aliases: true, permitted_classes: [Date, Symbol])
p h
p YAML.load("- 1\n- [2, 3]\n- {a: b}\n"), YAML.load("--- 42\n"), YAML.load("foo"), YAML.load("")
p YAML.safe_load("a: 1", symbolize_names: true)
begin
  YAML.load("a: &x 1\nb: *x\n")
rescue Psych::AliasesNotEnabled => e
  p e.class
end
puts({ "a" => 1, "b" => [1, "two", nil, true], "c" => { "d" => "x: y", "e" => [] }, :f => :g, "g" => "multi\nline\n", "h" => "", "i" => "123", "j" => [{ "k" => 1, "l" => 2 }, [1, 2]] }.to_yaml)
puts [1, [2, 3], { "a" => [4] }].to_yaml, "str".to_yaml, 1.5.to_yaml, nil.to_yaml

p [1, 2, 3, 4, 5, 6].pack("NnnnnN").bytes, "\x00\x00\x00\x01\x00\x02".unpack("Nn"), ["abc"].pack("m0"), ["abc"].pack("m"), "YWJj".unpack1("m0")
p ["61626364"].pack("H*"), "abcd".unpack1("H*"), "abcd".unpack("H2H2"), ["a", "b"].pack("A3a2").bytes, [65, 66].pack("C*"), [0x2603].pack("U")
p [1, -2].pack("s<l>").bytes, "\x01\x00\xfe\xff\xff\xff".unpack("s<l<"), [1].pack("Q>").bytes, "hi\0there".unpack("Z*Z*")
