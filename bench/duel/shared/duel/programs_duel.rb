# frozen_string_literal: true

# Each of bench/*.rb as a whole process: the baseline tree's bin/run runs it
# on CRuby with YJIT, the candidate's on Corundum (see bench/duel/README.md).
%w[fib fib_typed loop objects collections strings weakness_push].each do |name|
  duel_process name, "bin/run", "programs/#{name}.rb"
end
