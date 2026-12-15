#!/usr/bin/env bash
# Benchmarks Corundum (compiled + interpreted) against CRuby with and without YJIT.
#
#   bench/run.sh            # all benchmarks
#   bench/run.sh fib loop   # selected ones
#
# Two numbers per run:
#   * "in-program" — the time each program measures itself (monotonic clock around
#     the work; excludes VM boot and, for Corundum, parsing + compiling)
#   * "wall" — hyperfine's end-to-end time, including VM boot and compilation
set -euo pipefail
cd "$(dirname "$0")/.."

mix escript.build >/dev/null
RUNS=${RUNS:-5}
OUT=bench/results
mkdir -p "$OUT"

names=("$@")
if [ ${#names[@]} -eq 0 ]; then
  names=(fib fib_typed loop objects collections strings weakness_push)
fi

# The tree-walking interpreter is only run where it finishes in reasonable time.
interp_ok=" fib fib_typed objects strings weakness_push "

intime() { # median in-program time of N runs
  local cmd=$1 f=$2
  for _ in $(seq "$RUNS"); do $cmd "$f" 2>&1 >/dev/null | sed -n 's/^time //p'; done | sort -n | awk '{a[NR]=$1} END {print a[int((NR+1)/2)]}'
}

printf "%-14s %10s %10s %12s %12s\n" benchmark "yjit" "ruby" "corundum" "interp" | tee "$OUT/in_program.txt"
for n in "${names[@]}"; do
  f=bench/$n.rb
  expected=$(ruby --yjit "$f" 2>/dev/null)
  got=$(./corundum --compile "$f" 2>/dev/null)
  [ "$expected" == "$got" ] || { echo "OUTPUT MISMATCH in $n"; exit 1; }

  y=$(intime "ruby --yjit" "$f")
  r=$(intime "ruby" "$f")
  c=$(intime "./corundum --compile" "$f")
  i="-"
  [[ $interp_ok == *" $n "* ]] && i=$(RUNS=1 intime "./corundum --interp" "$f")
  printf "%-14s %10s %10s %12s %12s\n" "$n" "$y" "$r" "$c" "$i" | tee -a "$OUT/in_program.txt"
done

echo
echo "wall clock (hyperfine, includes VM boot + compile):"
for n in "${names[@]}"; do
  hyperfine -N --warmup 1 --runs "$RUNS" --style none \
    --export-markdown "$OUT/$n.md" \
    -n yjit "ruby --yjit bench/$n.rb" \
    -n ruby "ruby bench/$n.rb" \
    -n corundum "./corundum --compile bench/$n.rb" >/dev/null 2>&1
  echo "## $n"; cat "$OUT/$n.md"; echo
done
