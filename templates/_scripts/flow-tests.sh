#!/bin/bash
# flow-tests.sh --log FILE            read the results from a finished test run
# flow-tests.sh -- TEST-COMMAND...    run just the flow tests, then read them
#
# Checks that every user flow tested so far still works, including flows from
# earlier phases (#68). Used by /apple:verify 3.2b. Run from the project root.
#
# Reads .planning/flows.tsv, which /apple:walkthrough keeps (tab-separated):
#   phase  flow  goal  test           e.g.  1  F1  Save a note  AppUITests/NoteFlowTests/testF1SaveNote
# Flow ids restart in each phase, so a flow is known by phase + id.
#
# With a TEST-COMMAND it adds -only-testing for each flow test and turns
# parallel testing off (taps can be lost on Xcode's cloned simulators).
# Prints one line per flow: PASS / FAIL / NOT-RUN <TAB> phase/flow <TAB> goal <TAB> test
# and exits:
#   0  every flow passed
#   1  a flow failed
#   2  none failed, but some gave no result (deleted, renamed, skipped, not in the scheme)
#   3  nothing to check: no flows.tsv, or it lists no flows
#   4  couldn't run: wrong usage, or a row isn't phase/flow/goal/test
set -u
list=.planning/flows.tsv; log=""
case "${1:-}" in
  --log) log="${2:-}"; [ -f "$log" ] || { echo "flow-tests: log not found: $log" >&2; exit 4; } ;;
  --) shift; [ $# -gt 0 ] || { echo "flow-tests: no test command given" >&2; exit 4; } ;;
  *) echo "usage: flow-tests.sh --log FILE | -- TEST-COMMAND..." >&2; exit 4 ;;
esac
[ -f "$list" ] || { echo "No flow tests recorded yet ($list is missing)."; exit 3; }
rows=$(tr -d '\r' < "$list" | grep -vE '^(phase	|#|[[:space:]]*$)')
[ -n "$rows" ] || { echo "No flow tests recorded yet."; exit 3; }
bad=$(printf '%s\n' "$rows" | awk -F'\t' 'NF != 4 || $4 !~ /^[^\/]+\/[^\/]+\/[^\/]+$/')
[ -z "$bad" ] || { printf 'flow-tests: expected phase, flow, goal and Target/Class/testMethod, separated by tabs:\n%s\n' "$bad" >&2; exit 4; }

if [ -z "$log" ]; then
  only=()
  while IFS= read -r t; do only+=("-only-testing:${t%()}"); done <<EOF
$(printf '%s\n' "$rows" | cut -f4 | sort -u)
EOF
  log=$(mktemp "${TMPDIR:-/tmp}/flow-tests.XXXXXX")
  "$@" -parallel-testing-enabled NO "${only[@]}" > "$log" 2>&1
  echo "(log: $log)"
fi

# Any failure of a test counts, even if another run of it passed.
printf '%s\n' "$rows" | LOG="$log" perl -F'\t' -lane '
  BEGIN {
    open my $f, "<", $ENV{LOG} or die;
    while (<$f>) {
      # XCTest: \x27-[Module.Class method]\x27   parallel runs: \x27Class.method()\x27 or \x27Class/method()\x27
      next unless /Test [Cc]ase \x27(?:-\[)?(?:[^\x27]*[.\/])?(\w+)[ .\/](\w+)(?:\(\))?\]?\x27 (passed|failed)/;
      $r{"$1/$2"}{$3}++;
    }
  }
  ($phase, $flow, $goal, $test) = @F;
  (undef, $class, $method) = split m{/}, $test; $method =~ s/\(\)$//;
  $got = $r{"$class/$method"};
  $s = !$got ? "NOT-RUN" : $got->{failed} ? "FAIL" : "PASS";
  $n{$s}++; print join "\t", $s, "$phase/$flow", $goal, $test;
  END {
    printf "Flows: %d of %d passed, %d failed, %d gave no result.\n", $n{PASS}//0, $., $n{FAIL}//0, $n{"NOT-RUN"}//0;
    $? = $n{FAIL} ? 1 : $n{"NOT-RUN"} ? 2 : 0;
  }
'
