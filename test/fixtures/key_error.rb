# KeyError#key and #receiver, from the core methods that raise it
begin; {a: 1}.fetch(:b); rescue KeyError => e; p e.key, e.receiver, e.message; end
begin; {"a" => 1}.fetch_values("a", "z"); rescue KeyError => e; p e.key, e.receiver; end
begin; ENV.fetch("NOPE_X"); rescue KeyError => e; p e.key, e.message; end
begin; format("%{x}", {y: 1}); rescue KeyError => e; p e.key, e.receiver, e.message; end
begin; raise KeyError.new("m", receiver: {q: 1}, key: :z); rescue KeyError => e; p e.key, e.receiver, e.message; end
begin; KeyError.new("m").key; rescue ArgumentError => e; p e.message; end
begin; KeyError.new("m").receiver; rescue ArgumentError => e; p e.message; end
p KeyError.superclass, (begin; {}.fetch(1); rescue IndexError; "an IndexError"; end)
