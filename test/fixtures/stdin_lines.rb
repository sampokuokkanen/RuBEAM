# Standard input, by line and whole
p gets, gets(chomp: true), $stdin.gets, STDIN.gets(chomp: true)
$stdin.each_line { |line| p line; break if line == "e\n" }
p $stdin.readlines.first, $stdin.read, gets, $stdin.gets, $stdin.readlines
