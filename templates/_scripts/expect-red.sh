#!/bin/bash
# expect-red.sh [--at REF] [--copy PATH]... [--swap PATH OLD NEW] [--patch FILE] [--log FILE] -- TEST-COMMAND...
#
# Proves tests can fail (#111). Runs TEST-COMMAND in a throwaway copy of the
# repo (a git worktree of REF, default HEAD), never in your working tree:
#   --copy PATH   copy this file from your working tree into the copy first
#                 (build: the task's new tests, run against the pre-task code)
#   --swap PATH OLD NEW
#                 in the copy, replace the exact text OLD (must occur once)
#                 with NEW (verify: a planted bug, run against the finished code)
#   --patch FILE  apply this diff to the copy first (same use as --swap)
#   --no-build-check
#                 the command isn't a compiler (e.g. swiftlint, whose rule
#                 breaks look like compiler errors): any failure is RED
# Run from the project root. The copy is removed afterwards, whatever happens.
#
# Prints one line and exits:
#   0 RED        a test failed: good, they notice
#   1 GREEN      tests ran and passed: they check nothing here
#   2 SETUP      proves nothing: not a repo, patch didn't apply, no tests ran,
#                no simulator, or the build broke for another reason
#   3 NO-BUILD   code didn't compile (fine for a brand-new type in build;
#                a planted bug must compile, so pick another in verify)
set -u
ref=HEAD; patch=""; log=""; copies=(); swaps=(); buildcheck=1
while [ $# -gt 0 ]; do
  case "$1" in
    --at) ref="$2"; shift 2 ;;
    --copy) copies+=("$2"); shift 2 ;;
    --swap) [ $# -ge 4 ] || { echo "SETUP: --swap needs PATH OLD NEW"; exit 2; }; swaps+=("$2" "$3" "$4"); shift 4 ;;
    --patch) patch="$2"; shift 2 ;;
    --log) log="$2"; shift 2 ;;
    --no-build-check) buildcheck=0; shift ;;
    --) shift; break ;;
    *) echo "usage: expect-red.sh [--at REF] [--copy PATH]... [--swap PATH OLD NEW] [--patch FILE] [--log FILE] -- TEST-COMMAND..." >&2; exit 2 ;;
  esac
done
[ $# -gt 0 ] || { echo "SETUP: no test command given"; exit 2; }
root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "SETUP: not inside a git repository"; exit 2; }
cd "$root" || exit 2
case "$patch" in ""|/*) ;; *) patch="$root/$patch" ;; esac

scratch=$(mktemp -d "${TMPDIR:-/tmp}/expect-red.XXXXXX")
wt="$scratch/repo"
[ -n "$log" ] || log="$scratch.log"
cleanup() { git worktree remove --force "$wt" >/dev/null 2>&1; git worktree prune >/dev/null 2>&1; rm -rf "$scratch"; }
trap cleanup EXIT

git worktree add --detach -q "$wt" "$ref" 2>/dev/null || { echo "SETUP: can't check out $ref"; exit 2; }
for p in ${copies[@]+"${copies[@]}"}; do
  [ -f "$p" ] || { echo "SETUP: --copy file not found: $p"; exit 2; }
  mkdir -p "$wt/$(dirname "$p")" && cp "$p" "$wt/$p"
done
if [ -n "$patch" ]; then
  [ -f "$patch" ] || { echo "SETUP: patch not found: $patch"; exit 2; }
  ( cd "$wt" && git apply "$patch" ) 2>/dev/null || { echo "SETUP: patch didn't apply"; exit 2; }
fi
i=0
while [ $i -lt ${#swaps[@]} ]; do
  f="$wt/${swaps[$i]}"
  [ -f "$f" ] || { echo "SETUP: --swap file not found: ${swaps[$i]}"; exit 2; }
  n=$(OLD="${swaps[$((i+1))]}" perl -0777 -ne '$c = () = /\Q$ENV{OLD}\E/g; print $c' "$f")
  [ "$n" = 1 ] || { echo "SETUP: --swap text found $n times in ${swaps[$i]} (needs exactly 1)"; exit 2; }
  OLD="${swaps[$((i+1))]}" NEW="${swaps[$((i+2))]}" perl -0777 -pi -e 's/\Q$ENV{OLD}\E/$ENV{NEW}/' "$f"
  i=$((i + 3))
done

( cd "$wt" && "$@" ) > "$log" 2>&1
code=$?

# Xcode and Swift runs: an exit code alone proves nothing. A missing simulator, a
# hung runner or a broken package also exits non-zero, and a mistyped test name
# runs 0 tests and succeeds. So RED needs a test that failed, GREEN one that passed.
swiftrun=0
case " $* " in *xcodebuild*|*"swift test"*) swiftrun=1 ;; esac
grep -qE "^\*\* (TEST|BUILD) |^xcodebuild: error|^Testing (started|failed)|^[[:space:]]*Executed [0-9]+ test|Test run with [0-9]+ test|No matching test cases" "$log" && swiftrun=1
[ "$buildcheck" = 1 ] || swiftrun=0

if [ "$swiftrun" = 1 ]; then
  # Result lines: XCTest "Test Case '-[A b]' passed (", Xcode's parallel runs
  # "Test case 'A/b()' passed on '…' (", Swift Testing "✔ Test b() passed after".
  # Not results: suites, "Test run with …", "Test case passing 1 argument …".
  # "Executed 0 tests" is ignored: Xcode prints it for the empty XCTest half of
  # every Swift Testing run.
  counts=$(perl -ne '
    if (/Test [Cc]ase \x27.+\x27 (passed|failed) (?:on \x27.*\x27 )?\(/
        or /(?:^|\W)Test (?!run with|case passing)\S.* (passed|failed) after [0-9.]+ seconds/) { $n{$1}++ }
    elsif (/: error: -\[\S+ \S+\] : /) { $n{failed}++ }
    elsif (/Test [Cc]ase \x27.+\x27 started|◇ Test (?!run started|case passing)\S.* started/) { $started++ }
    elsif (/Fatal error: |Restarting after unexpected exit|Test crashed with signal|unexpected signal code/) { $crash++ }
    END { printf "%d %d %d", $n{passed}//0, $n{failed}//0, ($started && $crash) ? 1 : 0 }
  ' "$log")
  read -r passed failed crashed <<EOF
$counts
EOF
  if [ "$code" -ne 0 ] && [ $((failed + crashed)) -gt 0 ]; then echo "RED (log: $log)"; exit 0; fi
  if [ "$code" -eq 0 ] && [ "$passed" -gt 0 ]; then echo "GREEN (log: $log)"; exit 1; fi
fi

# A compiler error has file:line:column; a failed XCTest assertion has only file:line.
if [ "$buildcheck" = 1 ] && grep -qE '\.swift:[0-9]+:[0-9]+: error:|error: compile command failed|Undefined symbols? for architecture' "$log"; then
  echo "NO-BUILD (log: $log)"; exit 3
fi
if [ "$swiftrun" = 1 ]; then
  if [ "$passed" -gt 0 ]; then
    echo "SETUP: the command failed but no test did (log: $log)"
  elif grep -qE '\*\* BUILD FAILED \*\*|Testing cancelled because the build failed' "$log"; then
    echo "SETUP: the build failed before any test ran, and not on a compile error (log: $log)"
  else
    echo "SETUP: no tests ran; check the test names (Swift Testing names end in \"()\"), the simulator and the scheme (log: $log)"
  fi
  exit 2
fi
if [ "$code" -ne 0 ]; then echo "RED (log: $log)"; exit 0; fi
echo "GREEN (log: $log)"; exit 1
