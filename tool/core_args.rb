# What CRuby says of a core method called with the wrong arguments: writes
# lib/corundum/core_args.txt, which Corundum.CoreArgs reads (see there).
#   ruby tool/core_args.rb
# Each method is called with 9 arguments, then none, for how many it takes, and
# with a plain Object, then nil, in each place, for the error that gives. Then
# with a value of each core class, for those the place takes: `s[1..]` is fine,
# though `s[Object.new]` asks for an Integer.
RECEIVERS = { "String" => "abc", "Array" => [1, 2], "Hash" => { a: 1 }, "Integer" => 3, "Float" => 1.5, "Symbol" => :abc, "Range" => (1..3) }
SAMPLES = { "Integer" => 1, "String" => "a", "Array" => [1], "Hash" => {}, "Regexp" => /a/ }
CLASSES = { "Integer" => 1, "Float" => 1.0, "String" => "a", "Symbol" => :a, "Array" => [1], "Hash" => { 1 => 1 }, "Range" => (0..1), "Regexp" => /a/, "Proc" => proc { }, "Rational" => 1r, "Complex" => 1i, "TrueClass" => true }
# (not to be called: they print, or answer for any object)
SKIP = Object.instance_methods.map(&:to_s) + %w[pack unpack unpack1 encode]
KEEP = %w[<=> == === =~]

class Probe; end

def error(recv, name, args)
  recv = recv.dup
  recv.public_send(name, *args)
  nil
rescue Exception => e
  e
end

out = []
RECEIVERS.each do |cls, recv|
  (recv.class.public_instance_methods.map(&:to_s) - SKIP + KEEP).uniq.sort.each do |m|
    next unless recv.respond_to?(m)
    range = nil
    [[Probe.new] * 9, []].each do |args|
      e = error(recv, m, args)
      range ||= e.message[/given \d+, expected ([\d.+]+)/, 1] if e.is_a?(ArgumentError)
    end
    max = range.nil? || range.end_with?("+") ? 3 : range[/\d+\z/].to_i
    good = []
    types = Array.new([max, 4].min) do |i|
      found = [Probe.new, nil].map do |bad|
        e = error(recv, m, good + [bad])
        # (too few arguments: the later ones as this one's sample)
        e = error(recv, m, good + [bad, 1]) if e.is_a?(ArgumentError) && e.message.include?("wrong number")
        next if e.nil? || e.message.include?("wrong number") || !(TypeError === e || ArgumentError === e)
        msg = e.message.gsub(/#<Probe[^>]*>|Probe/, "%s")
        # (one that names the value is only good for that value)
        "#{e.class}:#{msg}" if bad.nil? || msg.include?("%s") || msg == "not an integer"
      end
      want = found[0]&.[](/into (\w+)|expected (\w+)/) && ($1 || $2)
      # (taken: some call with it works, or the shortest one Ruby doesn't refuse
      # for its number of arguments fails for another reason than this value)
      takes = CLASSES.select do |_, v|
        errors = [[], [1], ["a"], [1, "a"], [1, 1]].map { |rest| error(recv, m, good + [v] + rest) }
        first = errors.find { |e| e.nil? || !e.message.include?("wrong number") }
        said = [v.class.to_s, v.inspect].map { |x| found[0].to_s.split(":", 2).last.to_s.sub("%s", x) }
        errors.include?(nil) || (first && !said.include?(first.message))
      end
      good << SAMPLES.fetch(want, 1)
      found + [takes.keys.join(",")]
    end
    types.pop while types.any? && types.last[0, 2] == [nil, nil]
    out << [cls, m, range || "*", *types.flat_map { |a, b, c| [a || "-", b || "-", c] }].join("\t")
  end
end
File.write(File.expand_path("../lib/corundum/core_args.txt", __dir__), out.join("\n") + "\n")
