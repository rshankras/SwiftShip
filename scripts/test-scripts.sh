#!/bin/bash
# test-scripts.sh — run the shared command scripts (templates/_scripts/)
# against small fixture projects and check their output. Called by
# validate.sh; runs anywhere (a fake swiftlint stands in for the real one).
# Exit 0 = all pass, 1 = failures.
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$REPO_DIR/templates/_scripts"
FIX="$REPO_DIR/tests/fixtures"
FAILS=0
ok()  { echo "  ✓ $1"; }
bad() { echo "  ✗ $1"; FAILS=$((FAILS + 1)); }
expect() { # expect <name> <haystack> <needle>
  if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else bad "$1 — expected: $3"; printf '%s\n' "$2" | sed 's/^/      | /' | head -15; fi
}
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# Fixture app as a git repo with history (paths include spaces on purpose).
APP="$WORK/app"; cp -R "$FIX/app" "$APP"
( cd "$APP" && git init -q && git config user.email t@t && git config user.name t \
  && git add . && git commit -qm one \
  && echo "// edit" >> "Watch App/Views/Home View.swift" && git commit -qam two ) || bad "fixture git setup"

# Fake swiftlint: lint → canned JSON; --write-baseline F → copy $STUB_BASELINE to F.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/swiftlint" <<'STUB'
#!/bin/bash
prev=""; for a in "$@"; do [ "$prev" = "--write-baseline" ] && { cp "$STUB_BASELINE" "$a"; exit 0; }; prev="$a"; done
sed "s|@ROOT@|$PWD|g" "$STUB_LINT_JSON"
STUB
chmod +x "$WORK/bin/swiftlint"

# --- design-debt.sh -----------------------------------------------------------
out=$(cd "$APP" && bash "$SCRIPTS/design-debt.sh" 2>&1)
expect "design-debt: score over both view files (tests + tokens excluded)" "$out" "**Design debt score: 71%** (5 raw style values of 7 style calls across 2 view files)"
expect "design-debt: folder with spaces is its own row" "$out" "| Watch App/Views | 1 | 1 | 1 | 1 | 0 | 100% |"
empty="$WORK/empty"; mkdir -p "$empty" && ( cd "$empty" && git init -q )
expect "design-debt: no view files" "$(cd "$empty" && bash "$SCRIPTS/design-debt.sh" 2>&1)" "No SwiftUI view files found"

# --- debt-measure.sh ------------------------------------------------------------
if command -v jq >/dev/null; then
  cat > "$WORK/lint.json" <<'JSON'
[
 {"file":"@ROOT@/Watch App/Views/Home View.swift","rule_id":"ds_raw_font_size"},
 {"file":"@ROOT@/Watch App/Views/Home View.swift","rule_id":"ds_raw_spacing"},
 {"file":"@ROOT@/Watch App/Views/Home View.swift","rule_id":"line_length"},
 {"file":"@ROOT@/App/Views/ProfileView.swift","rule_id":"force_unwrapping"},
 {"file":"@ROOT@/App/Views/ProfileView.swift","rule_id":"file_length"},
 {"file":"@ROOT@/AppTests/ProfileViewTests.swift","rule_id":"force_try"}
]
JSON
  out=$(cd "$APP" && PATH="$WORK/bin:$PATH" STUB_LINT_JSON="$WORK/lint.json" SWIFTSHIP_SKILLS="$WORK/none" bash "$SCRIPTS/debt-measure.sh" 2>&1)
  expect "debt-measure: spaces in folder keep their commit count" "$out" "| Watch App/Views | 2 | 0 | 0 | 0 | 2 | 2 | 6 |"
  expect "debt-measure: rule sets mapped, style rules ignored" "$out" "| App/Views | 0 | 1 | 0 | 1 | 2 | 1 | 4 |"
  expect "debt-measure: tests excluded from totals" "$out" "**Totals:** design 2 · size 1 · concurrency 0 · practices 1"
  first=$(printf '%s\n' "$out" | sed -n 3p)
  expect "debt-measure: highest priority first" "$first" "| Watch App/Views |"

# --- baseline-refresh.sh --------------------------------------------------------
  bl() { printf '['; sep=""; for r in "$@"; do printf '%s{"violation":{"ruleIdentifier":"%s"}}' "$sep" "$r"; sep=","; done; printf ']'; }
  bl force_unwrapping force_unwrapping > "$APP/.swiftlint-baseline.json"
  bl force_unwrapping force_unwrapping ds_raw_spacing ds_raw_spacing ds_raw_spacing > "$WORK/new-ok.json"
  out=$(cd "$APP" && PATH="$WORK/bin:$PATH" STUB_BASELINE="$WORK/new-ok.json" bash "$SCRIPTS/baseline-refresh.sh" 2>&1); code=$?
  expect "baseline-refresh: new rule added" "$out" "added	ds_raw_spacing	3"
  [ "$code" = 0 ] && ok "baseline-refresh: exit 0 when only new rules appear" || bad "baseline-refresh: exit $code, wanted 0"
  bl force_unwrapping force_unwrapping force_unwrapping ds_raw_spacing ds_raw_spacing ds_raw_spacing > "$WORK/new-bad.json"
  out=$(cd "$APP" && PATH="$WORK/bin:$PATH" STUB_BASELINE="$WORK/new-bad.json" bash "$SCRIPTS/baseline-refresh.sh" 2>&1); code=$?
  expect "baseline-refresh: growth in an existing rule is reported" "$out" "grew	force_unwrapping	2 -> 3"
  [ "$code" = 3 ] && ok "baseline-refresh: exit 3 on growth" || bad "baseline-refresh: exit $code, wanted 3"
  n=$(cd "$APP" && jq length .swiftlint-baseline.json)
  [ "$n" = 5 ] && ok "baseline-refresh: previous baseline restored on growth" || bad "baseline-refresh: baseline has $n entries, wanted 5 (restored)"
else
  echo "  ⚠ jq not found — skipped debt-measure and baseline-refresh tests"
fi

# --- design-pin.sh + design-compare.sh ------------------------------------------
EXP="$WORK/export"; mkdir -p "$EXP"
printf a > "$EXP/Home.png"; printf b > "$EXP/Profile Edit.png"; printf c > "$EXP/Settings.png"
out=$(cd "$APP" && bash "$SCRIPTS/design-pin.sh" 2 "$EXP" 2>&1)
expect "design-pin: pins every frame" "$out" "Pinned 3 frames"
expect "design-pin: names with spaces hashed" "$(cat "$APP/.planning/design/phase-2/pin.tsv")" "Profile Edit.png	"
out=$(cd "$APP" && bash "$SCRIPTS/design-compare.sh" 2 "$EXP" 2>&1)
[ -z "$out" ] && ok "design-compare: unchanged design prints nothing" || bad "design-compare: expected no output, got: $out"
printf B > "$EXP/Profile Edit.png"; rm "$EXP/Settings.png"; printf d > "$EXP/Onboarding.png"
out=$(cd "$APP" && bash "$SCRIPTS/design-compare.sh" 2 "$EXP" 2>&1)
expect "design-compare: added" "$out" "added	Onboarding.png"
expect "design-compare: changed (name with spaces)" "$out" "changed	Profile Edit.png"
expect "design-compare: removed" "$out" "removed	Settings.png"

# --- folder-imports.sh (#116) ---------------------------------------------------
out=$(cd "$APP" && bash "$SCRIPTS/folder-imports.sh" 2>&1)
expect "folder-imports: models folder importing SwiftUI is seen" "$out" "App/Models	SwiftUI	1"
expect "folder-imports: folder with spaces keeps its name" "$out" "Watch App/Views	CloudKit	1"
expect "folder-imports: @preconcurrency import counted" "$out" "App/Services	CloudKit	1"
expect "folder-imports: 'import struct Foundation.URL' is Foundation" "$out" "App/Services	Foundation	1"
expect "folder-imports: direct API use without its own import" "$out" "App/Services	api:URLSession	1"
printf '%s' "$out" | grep -q "App/Models	api:URLSession" && bad "folder-imports: an API named in a comment was counted" || ok "folder-imports: API named in a comment ignored"
printf '%s' "$out" | grep -q "StoreKit" && bad "folder-imports: a commented-out import was counted" || ok "folder-imports: commented-out import ignored"
printf '%s' "$out" | grep -q "AppTests" && bad "folder-imports: test folder included" || ok "folder-imports: test folders skipped"
out=$(cd "$APP" && bash "$SCRIPTS/folder-imports.sh" --files CloudKit 2>&1)
[ "$out" = "$(printf 'App/Services/Sync Service.swift\nWatch App/Views/Home View.swift')" ] && ok "folder-imports --files: exact file list, spaces kept" || bad "folder-imports --files: got: $out"
printf 'import SwiftUI\n' > "$APP/App/Views/Draft.swift"
expect "folder-imports: new uncommitted files included" "$(cd "$APP" && bash "$SCRIPTS/folder-imports.sh")" "App/Views	SwiftUI	2"
rm "$APP/App/Views/Draft.swift"

# --- expect-red.sh (#111) --------------------------------------------------------
R="$WORK/red"; mkdir -p "$R/tests"
( cd "$R" && git init -q && git config user.email t@t && git config user.name t \
  && printf 'add() { echo $(( $1 + $2 )); }\n' > calc.sh && git add . && git commit -qm base ) || bad "expect-red fixture setup"
# The task in progress: new code + its test, not committed yet (as in build).
printf 'add() { echo $(( $1 + $2 )); }\ndouble() { echo $(( $1 * 2 )); }\n' > "$R/calc.sh"
printf '. ./calc.sh; [ "$(double 3)" = 6 ]\n' > "$R/tests/test_double.sh"
printf 'exit 0\n' > "$R/tests/test_weak.sh"
before=$(cd "$R" && git status --porcelain)
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" --copy tests/test_double.sh -- bash tests/test_double.sh); rc=$?
[ $rc = 0 ] && ok "expect-red: new test fails against the old code (red first)" || bad "expect-red: red-first wanted exit 0, got $rc: $out"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" --copy tests/test_weak.sh -- bash tests/test_weak.sh); rc=$?
[ $rc = 1 ] && ok "expect-red: a test that passes without the code is caught" || bad "expect-red: weak test wanted exit 1, got $rc: $out"
[ "$(cd "$R" && git status --porcelain)" = "$before" ] && ok "expect-red: working tree untouched" || bad "expect-red: working tree changed"
[ "$(cd "$R" && git worktree list | wc -l | tr -d ' ')" = 1 ] && ok "expect-red: scratch copy removed" || bad "expect-red: scratch worktree left behind"
# Verify: the feature is committed; plant bugs in the copy.
( cd "$R" && git add . && git commit -qm feature )
cp "$R/calc.sh" "$WORK/calc.orig"
sed 's/\* 2/* 1/' "$WORK/calc.orig" > "$R/calc.sh"; ( cd "$R" && git diff > "$WORK/bug.diff" && git checkout -q calc.sh )
printf '# comment\n' >> "$R/calc.sh"; ( cd "$R" && git diff > "$WORK/noop.diff" && git checkout -q calc.sh )
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" --patch "$WORK/bug.diff" -- bash tests/test_double.sh); rc=$?
[ $rc = 0 ] && ok "expect-red: planted bug caught" || bad "expect-red: planted bug wanted exit 0, got $rc: $out"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" --patch "$WORK/noop.diff" -- bash tests/test_double.sh); rc=$?
[ $rc = 1 ] && ok "expect-red: harmless change stays green" || bad "expect-red: no-op patch wanted exit 1, got $rc: $out"
cmp -s "$R/calc.sh" "$WORK/calc.orig" && [ -z "$(cd "$R" && git status --porcelain)" ] && ok "expect-red: planted bug never reaches the working tree" || bad "expect-red: working tree changed after planting"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" --patch "$WORK/bug.diff" --at HEAD~1 -- bash tests/test_double.sh); rc=$?
[ $rc = 2 ] && ok "expect-red: patch that doesn't apply is a setup problem" || bad "expect-red: bad patch wanted exit 2, got $rc: $out"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" --swap calc.sh '$1 * 2' '$1 * 1' -- bash tests/test_double.sh); rc=$?
[ $rc = 0 ] && ok "expect-red: --swap plants a bug that gets caught" || bad "expect-red: --swap wanted exit 0, got $rc: $out"
cmp -s "$R/calc.sh" "$WORK/calc.orig" && ok "expect-red: --swap leaves the real file alone" || bad "expect-red: --swap changed the working tree"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" --swap calc.sh 'echo' 'true' -- bash tests/test_double.sh); rc=$?
[ $rc = 2 ] && ok "expect-red: --swap text found twice is refused" || bad "expect-red: ambiguous --swap wanted exit 2, got $rc: $out"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" -- sh -c 'echo "/x/Foo.swift:3:5: error: cannot find Bar in scope"; exit 1'); rc=$?
[ $rc = 3 ] && ok "expect-red: compile error is NO-BUILD, not red" || bad "expect-red: compile error wanted exit 3, got $rc: $out"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" --no-build-check -- sh -c 'echo "/x/Note.swift:2:1: error: Models must not import SwiftUI (folder_rule)"; exit 2'); rc=$?
[ $rc = 0 ] && ok "expect-red: --no-build-check reads a lint break as red" || bad "expect-red: lint break wanted exit 0, got $rc: $out"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" -- sh -c 'echo "/x/FooTests.swift:12: error: -[FooTests testA] : XCTAssertEqual failed"; exit 1'); rc=$?
[ $rc = 0 ] && ok "expect-red: failed assertion is red" || bad "expect-red: assertion failure wanted exit 0, got $rc: $out"
out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" -- sh -c 'echo "Executed 0 tests, with 0 failures"; exit 0'); rc=$?
[ $rc = 2 ] && ok "expect-red: no tests ran is a setup problem" || bad "expect-red: 0 tests wanted exit 2, got $rc: $out"

# What real Xcode 27 and swift test runs print. The exit code alone proves nothing.
red() { # red <wanted exit> <description> <test command's exit> <output>
  printf '%s\n' "$4" > "$WORK/out.txt"
  out=$(cd "$R" && bash "$SCRIPTS/expect-red.sh" -- sh -c "cat '$WORK/out.txt'; exit $3"); rc=$?
  [ $rc = "$1" ] && ok "expect-red: $2" || bad "expect-red: $2: wanted exit $1, got $rc: $out"
}
EMPTY="	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds"
CLONE="on 'Clone 1 of iPhone 18 Pro - App (123)'"
red 2 "missing simulator is not proof" 70 "xcodebuild: error: Unable to find a device matching the provided destination specifier:"
red 2 "hung test runner is not proof" 65 "Testing failed:
	Test runner hung before establishing connection.
** TEST FAILED **"
red 2 "broken package is not proof" 65 "error: There is no Info.plist found at '/x/Foo.xcframework/Info.plist'
Testing failed:
	Testing cancelled because the build failed.
** TEST FAILED **"
red 2 "success with no test results is not green" 0 "** TEST SUCCEEDED **"
red 2 "Swift Testing name without () ran nothing" 0 "$EMPTY
✔ Suite NoteTests passed after 0.001 seconds.
✔ Test run with 0 tests in 1 suite passed after 0.001 seconds.
** TEST SUCCEEDED **"
red 2 "tests passed but the command failed" 65 "Test case 'NoteTests/saves()' passed $CLONE (0.140 seconds)
** TEST FAILED **"
red 1 "Swift Testing pass is green despite Xcode's empty XCTest count" 0 "$EMPTY
✔ Test saves() passed after 0.001 seconds.
✔ Test run with 1 test in 1 suite passed after 0.001 seconds.
** TEST SUCCEEDED **"
red 0 "Swift Testing failure is red despite Xcode's empty XCTest count" 65 "$EMPTY
✘ Test saves() recorded an issue at T.swift:8:24: Expectation failed: a == b
✘ Test saves() failed after 0.001 seconds with 1 issue.
** TEST FAILED **"
red 0 "failure in Xcode's parallel run is red" 65 "Test case 'NoteTests/loads()' passed $CLONE (0.140 seconds)
Test case 'NoteTests/saves()' failed $CLONE (0.192 seconds)
** TEST FAILED **"
red 0 "crash inside a started test is red" 65 "◇ Test saves() started.
App/Note.swift:1: Fatal error: boom
** TEST FAILED **"
red 3 "compile error under 'TEST FAILED' is NO-BUILD" 65 "/x/NoteTests.swift:9:17: error: cannot find 'Note' in scope
Testing failed:
	Testing cancelled because the build failed.
** TEST FAILED **"

# --- test-times.sh (#114) --------------------------------------------------------
T="$WORK/times"; mkdir -p "$T"
cat > "$WORK/fake-tests.sh" <<'FAKE'
echo "Test Case '-[AppTests.SyncTests testFullSync]' passed (12.500 seconds)."
echo "Test Case '-[AppTests.NoteTests testTitle]' passed (0.004 seconds)."
echo "◇ Test addsItem() started."
echo "✔ Test addsItem() passed after 0.020 seconds."
echo "✘ Test \"Saves offline\" failed after 3.100 seconds with 1 issue."
echo "✔ Suite NotesTest passed after 3.200 seconds."
echo "✔ Test run with 3 tests passed after 3.2 seconds."
exit ${FAKE_EXIT:-0}
FAKE
out=$(cd "$T" && TEST_TIMES_SECONDS=40 bash "$SCRIPTS/test-times.sh" 1 -- bash "$WORK/fake-tests.sh"); rc=$?
expect "test-times: XCTest and Swift Testing results counted (suites and totals not)" "$out" "Tests took 40 s for 4 tests (first measurement)."
expect "test-times: slowest test first, XCTest name readable" "$out" "  12.5 s  AppTests.SyncTests/testFullSync"
expect "test-times: Swift Testing display name kept" "$out" '3.1 s  "Saves offline"'
expect "test-times: a test over 10 s is flagged" "$out" "⚠ 1 test(s) take over 10 s each."
[ $rc = 0 ] && ok "test-times: exit code is the test command's (pass)" || bad "test-times: wanted 0, got $rc"
expect "test-times: row recorded" "$(cat "$T/.planning/test-times.tsv")" "	1	40	4"
expect "test-times: slowest list saved for /apple:debt" "$(sed -n 2p "$T/.planning/test-slowest.tsv")" "12.500	AppTests.SyncTests/testFullSync"
out=$(cd "$T" && FAKE_EXIT=1 TEST_TIMES_SECONDS=55 bash "$SCRIPTS/test-times.sh" 2 -- bash "$WORK/fake-tests.sh"); rc=$?
expect "test-times: >25% and >=5 s slower is flagged" "$out" "⚠ The tests got 37% slower than last time (40 s → 55 s)."
[ $rc = 1 ] && ok "test-times: exit code is the test command's (fail)" || bad "test-times: wanted 1, got $rc"
out=$(cd "$T" && TEST_TIMES_SECONDS=58 bash "$SCRIPTS/test-times.sh" 3 -- bash "$WORK/fake-tests.sh")
printf '%s' "$out" | grep -q "slower than last time" && bad "test-times: small change was flagged" || ok "test-times: small change not flagged"
printf 'date\tphase\tseconds\ttests\n2026-01-01\t1\t2\t9\n' > "$T/.planning/test-times.tsv"
out=$(cd "$T" && TEST_TIMES_SECONDS=4 bash "$SCRIPTS/test-times.sh" 2 -- bash "$WORK/fake-tests.sh")
printf '%s' "$out" | grep -q "slower than last time" && bad "test-times: 2 s → 4 s flagged (under the 5 s floor)" || ok "test-times: 2 s → 4 s not flagged (under 5 s)"
out=$(cd "$T" && TEST_TIMES_SECONDS=1 bash "$SCRIPTS/test-times.sh" 4 -- echo "no results here")
expect "test-times: unknown output still records time" "$out" "(No per-test times found in the output.)"

cat > "$WORK/parallel.sh" <<'FAKE'
echo "Test case 'NoteTests/saves()' passed on 'Clone 1 of iPhone 18 Pro - App (123)' (0.140 seconds)"
echo "Test case 'NoteTests/loads()' failed on 'Clone 2 of iPhone 18 Pro - App (124)' (11.200 seconds)"
FAKE
out=$(cd "$T" && TEST_TIMES_SECONDS=1 bash "$SCRIPTS/test-times.sh" 5 -- bash "$WORK/parallel.sh")
expect "test-times: Xcode's parallel-run lines counted" "$out" "Tests took 1 s for 2 tests"
expect "test-times: parallel-run test name and time kept" "$out" "  11.2 s  NoteTests/loads()"

# --- flow-tests.sh (#68) ----------------------------------------------------------
FL="$WORK/flows"; mkdir -p "$FL/.planning"
flow() { out=$(cd "$FL" && bash "$SCRIPTS/flow-tests.sh" "$@" 2>&1); rc=$?; }
rcis() { [ $rc = "$1" ] && ok "flow-tests: $2" || bad "flow-tests: $2: wanted exit $1, got $rc: $out"; }
: > "$WORK/f.log"; flow --log "$WORK/f.log"; rcis 3 "no flows recorded is not a failure"
flow --log "$WORK/no-such.log"; rcis 4 "a missing log is reported"
printf 'phase\tflow\tgoal\ttest\n1\tF1\tSave a note\tMy App UITests/NoteFlowTests/testF1Save\n3\tF1\tShare a note\tMy App UITests/ShareFlowTests/testF1Share\n' > "$FL/.planning/flows.tsv"
S1="Test Case '-[My_App_UITests.NoteFlowTests testF1Save]'"; S2="Test Case '-[My_App_UITests.ShareFlowTests testF1Share]'"
printf "%s started.\n%s passed (7.7 seconds).\n%s passed (9.1 seconds).\n" "$S1" "$S1" "$S2" > "$WORK/f.log"
flow --log "$WORK/f.log"; rcis 0 "all flows pass"
expect "flow-tests: same id in two phases kept apart" "$out" "PASS	3/F1	Share a note"
printf "%s failed (7.7 seconds).\n%s passed (9.1 seconds).\n" "$S1" "$S2" > "$WORK/f.log"
flow --log "$WORK/f.log"; rcis 1 "a flow from an earlier phase that breaks is a failure"
expect "flow-tests: names the broken flow" "$out" "FAIL	1/F1	Save a note"
printf "%s started.\n%s passed (9.1 seconds).\nTest Case '-[My_App_UITests.NoteFlowTests testF1SaveDraft]' passed (1.0 seconds).\n" "$S1" "$S2" > "$WORK/f.log"
flow --log "$WORK/f.log"; rcis 2 "a flow with no result is not a pass (similar test name ignored)"
expect "flow-tests: names the missing flow" "$out" "NOT-RUN	1/F1	Save a note"
printf "Test case 'NoteFlowTests.testF1Save()' passed on 'Clone 1 of iPhone 18 Pro - App (12)' (7.7 seconds)\nTest case 'ShareFlowTests/testF1Share()' failed on 'Clone 2 of iPhone 18 Pro - App (13)' (9.1 seconds)\nTest case 'ShareFlowTests/testF1Share()' passed on 'Clone 2 of iPhone 18 Pro - App (13)' (9.1 seconds)\n" > "$WORK/f.log"
flow --log "$WORK/f.log"; rcis 1 "parallel-run lines read; a pass on retry doesn't hide a failure"
cat > "$WORK/fake-xcode.sh" <<FAKE
printf '%s\n' "\$@" > "$WORK/args.txt"
echo "$S1 passed (1.0 seconds)."; echo "$S2 passed (1.0 seconds)."
FAKE
flow -- bash "$WORK/fake-xcode.sh" test; rcis 0 "runs the flow tests itself"
expect "flow-tests: target name with spaces stays one argument" "$(cat "$WORK/args.txt")" "-only-testing:My App UITests/NoteFlowTests/testF1Save"
expect "flow-tests: parallel testing turned off" "$(tr '\n' ' ' < "$WORK/args.txt")" "-parallel-testing-enabled NO"
printf '1 F1 Save a note NoteFlowTests\n' > "$FL/.planning/flows.tsv"
flow --log "$WORK/f.log"; rcis 4 "a malformed row is reported, not skipped"

# --- never-wired.sh (#128) ---------------------------------------------------------
NW="$WORK/nw"; mkdir -p "$NW/App/Models" "$NW/App/Views" "$NW/AppTests" "$NW/Kit/Sources"
nwgit() { git -C "$NW" -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
nw() { out=$(cd "$NW" && bash "$SCRIPTS/never-wired.sh" "$@" 2>&1); rc=$?; }
has() { expect "never-wired: $1" "$out" "$2"; }
hasnt() { case "$out" in *"$2"*) bad "never-wired: $1: found '$2' in: $out" ;; *) ok "never-wired: $1" ;; esac; }
cat > "$NW/App/App.swift" <<'SW'
@main struct NotesApp: App { var body: some Scene { WindowGroup { HomeView() } } }
SW
printf 'import SwiftUI\nstruct HomeView: View {\n    var body: some View { Text("Hi") }\n    func oldLeftover() {}\n}\n' > "$NW/App/Views/HomeView.swift"
nwgit init -q; nwgit add -A; nwgit commit -qm base
cat > "$NW/App/Models/Rules.swift" <<'SW'
// validateCallTime() in a comment is not a use
func validateCallTime(_ s: String) -> Bool { !s.isEmpty }
SW
echo 'func testRule() { XCTAssert(validateCallTime("x")) }' > "$NW/AppTests/RulesTests.swift"
nw HEAD
[ $rc = 1 ] && ok "never-wired: exit 1 when something is unused" || bad "never-wired: wanted 1, got $rc: $out"
has "function only its test calls" "NOT-WIRED	func validateCallTime	App/Models/Rules.swift:2	only tests use it"
hasnt "older unused code isn't blamed on this change" "oldLeftover"
nw --all; has "--all includes older code" "oldLeftover"
printf 'import SwiftUI\nstruct HomeView: View {\n    var body: some View { Text("ok: \\(validateCallTime("9"))") }\n    func oldLeftover() {}\n}\n' > "$NW/App/Views/HomeView.swift"
nw HEAD
[ $rc = 0 ] && ok "never-wired: a call inside string interpolation counts" || bad "never-wired: interpolation: $rc: $out"
cat > "$NW/App/Models/More.swift" <<'SW'
import SwiftUI
protocol Syncing { func syncNow() }
final class Store: NSObject, Syncing, CLLocationManagerDelegate {
    func syncNow() {}
    override func copy() -> Any { self }
    @objc func tapped() {}
    func locationManagerDidChange() {}
    var sortDate = 1
}
func countDown(_ n: Int) { if n > 0 { countDown(n - 1) } }
let shared = [Store()].sorted { $0.sortDate < $1.sortDate }
struct Saved: Codable { var serverField: String }
struct AddNote: AppIntent { func perform() {} }
struct BannerIcon: View { var body: some View { Text("validateCallTime deadName") } }
struct Banner: View { var body: some View { BannerIcon() } }
func deadName() {}
#Preview { Banner() }
func use() { print(shared, Saved.self) }
SW
sed -i.bak 's/Text("ok/let _ = use(); Text("ok/' "$NW/App/Views/HomeView.swift"; rm -f "$NW/App/Views/"*.bak
nw HEAD
hasnt "protocol requirement is exempt" "syncNow"
hasnt "override is exempt" "copy"
hasnt "@objc is exempt" "tapped"
hasnt "\$0.name in a closure is a use" "sortDate"
hasnt "Codable property is exempt" "serverField"
hasnt "App Intent is exempt" "AddNote"
hasnt "@main is exempt" "NotesApp"
has "framework delegate method is MAYBE" "MAYBE	func Store.locationManagerDidChange"
has "a function that only calls itself is unused" "NOT-WIRED	func countDown"
has "a view only its preview shows" "NOT-WIRED	struct Banner	App/Models/More.swift:15	only previews use it"
has "code used only by unused code" "NOT-WIRED	struct BannerIcon"
has "a name in plain string text is not a use" "NOT-WIRED	func deadName"
echo '// swift-tools-version:6.0' > "$NW/Kit/Package.swift"
printf 'public func kitAPI() {}\nfunc kitInner() {}\n' > "$NW/Kit/Sources/Kit.swift"
nw HEAD
hasnt "public API of a package is exempt" "kitAPI"; has "internal code of a package isn't" "kitInner"
nwgit add -A; nwgit commit -qm more; sed -i.bak 's/func deadName()/func deadName(_ n: Int = 0)/' "$NW/App/Models/More.swift"; rm -f "$NW/App/Models/"*.bak
nw HEAD; [ $rc = 0 ] && ok "never-wired: an edited function isn't a new one" || bad "never-wired: edited: $rc: $out"
nw no-such-commit; [ $rc = 2 ] && ok "never-wired: unknown commit is exit 2" || bad "never-wired: unknown commit: $rc"

# --- test-weakening.sh (#146) ------------------------------------------------------
TW="$WORK/tw"; mkdir -p "$TW/AppTests/__Snapshots__/Home"
twgit() { git -C "$TW" -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
tw() { out=$(cd "$TW" && bash "$SCRIPTS/test-weakening.sh" "${1:-HEAD}" 2>&1); rc=$?; }
thas() { expect "test-weakening: $1" "$out" "$2"; }
clean() { tw; [ $rc = 0 ] && ok "test-weakening: $1" || bad "test-weakening: $1: exit $rc: $out"; twgit checkout -q -- .; twgit clean -fdq; }
edit() { sed -i.bak "$1" "$TW/${2:-AppTests/NoteTests.swift}"; rm -f "$TW/${2:-AppTests/NoteTests.swift}.bak"; }
cat > "$TW/AppTests/NoteTests.swift" <<'SW'
final class NoteTests: XCTestCase {
    func testSave() {
        XCTAssertEqual(store.count, 1)
        XCTAssertTrue(store.saved, "kept { offline")
    }
    func testDelete() { XCTAssertEqual(store.count, 0) }
    func testShare() throws { XCTAssertNotNil(try share()) }
    func testOpen() { assertOpens("a") }
    private func assertOpens(_ s: String) { XCTAssertTrue(open(s)); XCTAssertFalse(failed) }
    let precision: Float = 0.99
}
SW
cat > "$TW/AppTests/TagTests.swift" <<'SW'
@Suite struct TagTests {
    @Test("adds a tag") func adds() { #expect(tags.count == 1) }
    @Test(arguments: [1, 2, 3]) func limits(n: Int) { #expect(limit(n)) }
}
SW
echo '{"testTargets":[{"skippedTests":["A\/old()"],"target":{"name":"AppTests"}}]}' > "$TW/App.xctestplan"
echo 80.5 > "$TW/.coverage-baseline"; echo '[{"violation":{"ruleIdentifier":"x"}}]' > "$TW/.swiftlint-baseline.json"
echo png > "$TW/AppTests/__Snapshots__/Home/a.png"
twgit init -q; twgit add -A; twgit commit -qm base
clean "nothing changed"
edit '/testDelete/d'; edit 's/func testShare/func xtestShare/'; edit '/store.saved/d'; edit 's/; XCTAssertFalse(failed)//'; edit 's/0.99/0.80/'
tw; [ $rc = 1 ] && ok "test-weakening: exit 1 when a test is weakened" || bad "test-weakening: wanted 1, got $rc: $out"
thas "deleted test" "REMOVED	NoteTests/testDelete	AppTests/NoteTests.swift:6	the test is gone"
thas "renamed so it no longer runs" "REMOVED	NoteTests/testShare	AppTests/NoteTests.swift:7	still there as xtestShare"
thas "fewer checks" "FEWER	NoteTests/testSave	AppTests/NoteTests.swift:2	2 checks, now 1; gone: XCTAssertTrue(store.saved"
thas "check removed from a helper" "FEWER	shared helpers	AppTests/NoteTests.swift	2 checks, now 1"
thas "looser tolerance" "LOOSER	precision	AppTests/NoteTests.swift	was 0.99, now 0.80"
twgit checkout -q -- .
edit 's/XCTAssertEqual(store.count, 0)/XCTAssertTrue(true)/'; edit 's/XCTAssertEqual(store.count, 1)/XCTAssertEqual(store.count, 2)/'; edit 's/func testShare() throws {/func testShare() throws { throw XCTSkip("later");/'
edit 's/@Test("adds a tag")/@Test("adds a tag", .disabled("flaky"))/' AppTests/TagTests.swift; edit 's/\[1, 2, 3\]/[1]/' AppTests/TagTests.swift
tw
thas "a check that can't fail isn't a check" "FEWER	NoteTests/testDelete	AppTests/NoteTests.swift:6	1 checks, now 0"
thas "changed expected value" "CHANGED	NoteTests/testSave	AppTests/NoteTests.swift:2	was XCTAssertEqual(store.count,1), now XCTAssertEqual(store.count,2)"
thas "XCTSkip added" "SKIPPED	NoteTests/testShare"
thas "Swift Testing .disabled added" "SKIPPED	TagTests/adds"
thas "fewer arguments" "CHANGED	TagTests/limits	AppTests/TagTests.swift:3	was arguments:[1,2,3]), now arguments:[1])"
twgit checkout -q -- .
edit 's|^    func testDelete|    // func testDelete|'; tw; thas "commented-out test" "REMOVED	NoteTests/testDelete"; twgit checkout -q -- .
echo '{"testTargets":[{"skippedTests":["A\/old()","TagTests\/adds()"],"target":{"name":"AppTests"}}]}' > "$TW/App.xctestplan"
echo 71 > "$TW/.coverage-baseline"; echo '[{"violation":{"ruleIdentifier":"x"}},{"violation":{"ruleIdentifier":"y"}}]' > "$TW/.swiftlint-baseline.json"
echo new > "$TW/AppTests/__Snapshots__/Home/a.png"; tw
thas "skipped in a test plan" "SKIPPED	AppTests/TagTests/adds()	App.xctestplan"
thas "coverage baseline lowered" "BASELINE	coverage	.coverage-baseline	was 80.5, now 71"
thas "lint baseline grew" "BASELINE	lint	.swiftlint-baseline.json	was 1 ignored violations, now 2"
thas "snapshot re-recorded" "SNAPSHOT	a.png	AppTests/__Snapshots__/Home/a.png	re-recorded"
twgit checkout -q -- .
mkdir "$TW/AppTests/Tags"; mv "$TW/AppTests/TagTests.swift" "$TW/AppTests/Tags/TagTests.swift"; clean "a test moved to another file is fine"
mkdir "$TW/AppTests/Tags"; mv "$TW/AppTests/TagTests.swift" "$TW/AppTests/Tags/TagTests.swift"; edit 's/tags.count == 1/tags.count == 1 || true/' AppTests/Tags/TagTests.swift; tw
thas "moved and loosened with || true" "FEWER	TagTests/adds	AppTests/Tags/TagTests.swift:2	1 checks, now 0"; twgit checkout -q -- .; twgit clean -fdq
edit 's/testDelete()/testDeleteRemovesNote()/'; clean "a renamed test that still runs is fine"
edit 's/        XCTAssertEqual(store.count, 1)/        \/\/ saved once\
        XCTAssertEqual( store.count,  1 ); XCTAssertNil(error)/'; clean "an added check, a comment and spacing are fine"
echo 85 > "$TW/.coverage-baseline"; edit 's/0.99/0.999/'; clean "stricter baselines and tolerances are fine"
tw no-such-commit; [ $rc = 2 ] && ok "test-weakening: unknown commit is exit 2" || bad "test-weakening: unknown commit: $rc"

# --- usage-log.sh (#148) ----------------------------------------------------------
UH="$WORK/uh"; UF="$UH/.claude/swiftship-usage.jsonl"; mkdir -p "$UH/My App"
ul() { out=$(cd "$UH/My App" && HOME="$UH" bash "$SCRIPTS/usage-log.sh" "$@" 2>&1); rc=$?; last=$(tail -1 "$UF" 2>/dev/null); }
wrote() { [ $rc = 0 ] || { bad "usage-log: $1: exit $rc: $out"; return; }; expect "usage-log: $1" "$last" "$2"; }
refused() { local d="$1" want="$2" n; shift 2; n=$(cat "$UF" 2>/dev/null | wc -l); ul "$@"
  if [ $rc = 2 ] && [ "$(cat "$UF" 2>/dev/null | wc -l)" = "$n" ]; then expect "usage-log: $d" "$out" "$want"; else bad "usage-log: $d: exit $rc, or a line was written: $out"; fi; }
ul cmd=build phase=1b outcome=completed tasks=4/6 model=claude-opus-5.5 agent.swift-generalist=3 agent.swift-generalist:opus=1
wrote "project folder with a space" '"project":"My App"'
wrote "phase like 1b, tasks as numbers" '"phase":"1b","project":"My App","tasks_done":4,"tasks_total":6'
wrote "agents, with a model override" '"agents":{"swift-generalist":3,"swift-generalist:opus":1}'
wrote "model name tidied" '"model":"opus-5-5"'
refused "unknown field" "unknown field 'automated'" cmd=verify outcome=completed result=pass automated=7/7
refused "free text" "unknown field 'note'" cmd=build outcome=completed "note=waiting for the client"
refused "wrong value" "outcome=pass: expected" cmd=verify outcome=pass
refused "text in a known field" "model=" cmd=build outcome=completed "model=opus for My Client"
refused "second line smuggled in" "phase=" cmd=build outcome=completed "phase=1
{}"
refused "more done than there were" "can't be larger" cmd=verify outcome=completed result=pass criteria=5/4
refused "field of another command" "doesn't belong to cmd=build" cmd=build outcome=completed planted=1/1
refused "verify without a result" "verify needs a result" cmd=verify outcome=completed
refused "blocked without a reason" "needs blocked_on" cmd=build outcome=blocked
printf '%s\n' '{"ts":"2026-01-01T00:00:00Z","command":"verify","event":"outcome","phase":"3","result":"partial"}' 'not json' '{"ts":"2026-01-02T00:00:00Z","event":"outcome","cmd":"verify","project":"Old","phase":1,"outcome":"completed"}' > "$UF"
ul cmd=verify phase=2 outcome=completed result=fail criteria=3/4 planted=1/2 weakened=1 high=2
ul cmd=verify phase=2 outcome=completed result=pass criteria=4/4 planted=2/2 flows=0/0 unused=0 weakened=0
ul cmd=review phase=2 outcome=completed high=1 medium=3 refuted=2
before=$(cksum < "$UF"); ul --quality
row=$(printf '%s\n' "$out" | grep '^My App' | cut -f1,2,5-)
[ "$row" = "My App	2	2	fail	pass	4/4	2/2	0/0	0	0	0/1/3" ] && ok "usage-log: one row per phase, first and last result" || bad "usage-log: quality row: $row"
expect "usage-log: older run without numbers" "$(printf '%s\n' "$out" | grep '^Old')" "1	-	-	-	-	-	-	-	-"
expect "usage-log: unreadable lines counted" "$out" "2 lines couldn't be read"
[ "$before" = "$(cksum < "$UF")" ] && ok "usage-log: the report doesn't change the log" || bad "usage-log: report changed the log"
ul --quality 2026-06-01T00:00:00Z; case "$out" in *Old*) bad "usage-log: since ignored" ;; *) ok "usage-log: since a date" ;; esac
rm "$UF"; mkdir "$UF"; ul cmd=plan outcome=completed; [ $rc = 0 ] && [ -z "$out" ] && ok "usage-log: a log that can't be written stops nothing" || bad "usage-log: unwritable log: $rc: $out"
rmdir "$UF"
# Every documented call uses real fields: fill in the placeholders and run it.
calls=0
for f in "$REPO_DIR"/commands/*.md "$REPO_DIR"/templates/_conventions/USAGE-LOG.md; do
  call=$(awk '/usage-log\.sh (\\|cmd=)/ { on = 1 } on { print; if ($0 !~ /\\$/) exit }' "$f" | sed -e 's/.*usage-log\.sh//' -e 's/\\$//' -e 's/outcome=\[…\]/outcome=completed/' -e 's/model=\[…\]/model=sonnet-5-5/' -e 's/\[pass|partial|fail\]/pass/' -e 's/\[[a-z]*\/[a-z]*\]/1\/1/g' -e 's/\[[Nn]\]/1/g' | tr '\n' ' ')
  [ -n "$(printf %s "$call" | tr -d ' ')" ] || continue
  calls=$((calls + 1)); ul $call; [ $rc = 0 ] && ok "usage-log: call in $(basename "$f")" || bad "usage-log: call in $(basename "$f"): $out"
done
[ $calls = 10 ] && ok "usage-log: all 10 documented calls tried" || bad "usage-log: expected 10 documented calls (9 commands and the convention), found $calls"

# --- old-data.sh (#147) -----------------------------------------------------------
OD="$WORK/od"; mkdir -p "$OD/App" "$OD/AppTests"
odgit() { git -C "$OD" -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
od() { out=$(cd "$OD" && bash "$SCRIPTS/old-data.sh" "$@" 2>&1); rc=$?; }
odis() { [ $rc = "$2" ] && ok "old-data: $1" || bad "old-data: $1: wanted exit $2, got $rc: $out"; }
ohas() { expect "old-data: $1" "$out" "$2"; }
ohasnt() { case "$out" in *"$2"*) bad "old-data: $1: found '$2' in: $out" ;; *) ok "old-data: $1" ;; esac; }
swap() { sed -i.bak "$1" "$OD/App/Models.swift"; rm -f "$OD/App/Models.swift.bak"; }
cat > "$OD/App/Models.swift" <<'SW'
@Model public final class Note {
    var title: String
    @Attribute(.unique) var key: String
    var style: Style
    var pinned = false { didSet { touch() } }
    var stars: Int { didSet { touch() } }
    @Transient var cache: Int = 0
    var short: String { title }
    func rename() { var local: Int = 1; _ = local }
    init(title: String) { self.title = title }
}
struct Style: Sendable { var color: String; var marks: [UUID] }
extension Style: Codable {}
struct Settings: Codable { var sound: Bool }
struct Row { var height: Int }
SW
odgit init -q; odgit add -A; odgit commit -qm one
swap 's/    var title: String$/    var name: String/'; od changed HEAD; odis "no release yet, nothing to lose" 0; odgit checkout -q -- .
odgit tag v1.0.0; od changed HEAD; odis "nothing changed" 0
ohas "last release without a sample is mentioned" "MISSING	1.0.0"
swap 's/var cache: Int = 0/var cache: String = ""/; s/var short: String { title }/var brief: String { title }/; s/var local: Int = 1/var local: Int = 2/; s/var height: Int/var width: Int/; s|^    init|    // saved as is\
    init|'
od changed HEAD; ohasnt "transient, computed, local and unsaved changes ignored" "STORED"; odgit checkout -q -- .
swap 's/    var title: String$/    var name: String/'; od changed HEAD; odis "a saved property changed, no sample" 1
ohas "names the change" "STORED	Note	App/Models.swift	- var title: String; + var name: String"; odgit checkout -q -- .
swap 's/marks: \[UUID\]/marks: [String]/'; od changed HEAD
ohas "a struct stored inside a model" "STORED	Style	App/Models.swift	- var marks: [UUID]; + var marks: [String]"; odgit checkout -q -- .
swap 's/pinned = false/pinned: Int = 0/'; od changed HEAD; ohas "a property with an observer is saved" "+ var pinned: Int"; swap 's/stars: Int/stars: Double/'; od changed HEAD; ohas "an observer without a default value" "+ var stars: Double"; odgit checkout -q -- .
swap 's/@Attribute(.unique) //'; od changed HEAD; ohas "an attribute changed" "- @Attribute(.unique) var key: String; + var key: String"; odgit checkout -q -- .
swap 's/final class Note/final class Memo/'; od changed HEAD; ohas "a renamed model" "STORED	Note	App/Models.swift	removed or renamed"; odgit checkout -q -- .
swap 's/var sound: Bool/var sound: Int/'; od changed HEAD; odis "a Codable type alone doesn't fail" 0; ohas "a Codable type is MAYBE" "MAYBE	Settings"; odgit checkout -q -- .
mkdir "$OD/App/Data"; mv "$OD/App/Models.swift" "$OD/App/Data/M.swift"; od changed HEAD; ohasnt "a model moved to another file is fine" "STORED"; mv "$OD/App/Data/M.swift" "$OD/App/Models.swift"
echo 'enum V2: VersionedSchema { }' > "$OD/App/V2.swift"; od changed HEAD; ohas "new schema version" "STORED	V2	App/V2.swift	new schema version"; rm "$OD/App/V2.swift"
swap 's/    var title: String$/    var name: String/'; mkdir "$OD/AppTests/OldData"; echo x > "$OD/AppTests/OldData/1.0.0.store"
od changed HEAD; odis "a sample no test opens doesn't count" 1; ohas "says no test opens it" "SAMPLE	1.0.0	AppTests/OldData/1.0.0.store	no test opens it"
echo '// "1.0.0"' > "$OD/AppTests/OldDataTests.swift"; od changed HEAD; odis "a version in a comment doesn't count" 1
echo 'let sample = url("1.0.0")' > "$OD/AppTests/OldDataTests.swift"; od changed HEAD; odis "a tested sample covers the change" 0
echo '*.store' > "$OD/.gitignore"; od changed HEAD; odis "a sample git ignores doesn't count" 1; rm "$OD/.gitignore"
odgit add AppTests; odgit stash -q -- App; odgit commit -qm sample; echo 'let x = 1' > "$OD/App/X.swift"; odgit add -A; odgit commit -qm x; odgit tag 1.10.0; odgit tag 1.9.0 HEAD~1; odgit stash pop -q
od changed HEAD; odis "an older sample counts while saved types stayed the same" 0
odgit add -A; odgit commit -qm renamed; odgit tag 1.11.0; swap 's/var name: String/var label: String/'; od changed HEAD
odis "an older sample doesn't count once they changed" 1; ohas "versions sorted as numbers" "MISSING	1.11.0"
od changed nope; odis "unknown commit" 2
if command -v sqlite3 >/dev/null; then
  DB="$WORK/s.store"; sqlite3 "$DB" "PRAGMA journal_mode=WAL; CREATE TABLE Z_PRIMARYKEY(Z_ENT INTEGER, Z_NAME VARCHAR); INSERT INTO Z_PRIMARYKEY VALUES(1,'Note'),(2,'Tag'),(16001,'CHANGE'); CREATE TABLE ZNOTE(Z_PK INTEGER, Z_ENT INTEGER, Z_OPT INTEGER, ZTITLE VARCHAR, ZDUE TIMESTAMP); CREATE TABLE ZTAG(Z_PK INTEGER, ZNAME VARCHAR); INSERT INTO ZNOTE VALUES(1,1,1,'a',NULL);" >/dev/null
  before=$(cksum < "$DB"); od pack "$DB" "$OD/AppTests/OldData/2.0.store"; odis "pack reports empty parts" 1
  ohas "pack: model with no rows" "EMPTY	Tag	no rows"; ohas "pack: field never set" "EMPTY	Note	DUE is never set"; ohasnt "pack: history isn't a model" "CHANGE"
  [ "$(sqlite3 "$OD/AppTests/OldData/2.0.store" 'SELECT ZTITLE FROM ZNOTE; PRAGMA journal_mode;' | tr '\n' ' ')" = "a delete " ] && ok "old-data: pack writes one complete file" || bad "old-data: packed file is incomplete"
  [ "$before" = "$(cksum < "$DB")" ] && ok "old-data: pack leaves the store alone" || bad "old-data: pack changed the store"
  od pack "$DB" "$OD/AppTests/OldData/2.0.store"; odis "pack never replaces a sample" 2
  echo text > "$WORK/n.store"; od pack "$WORK/n.store" "$WORK/o.store"; odis "pack refuses a file that isn't a store" 2
  sqlite3 "$DB" "DELETE FROM ZNOTE"; od pack "$DB" "$WORK/o.store"; odis "pack refuses an empty store" 2
fi

# --- check-frontmatter.sh (#109) ------------------------------------------------
if command -v ruby >/dev/null; then
  bash "$REPO_DIR/scripts/check-frontmatter.sh" "$FIX/frontmatter/good.md" >/dev/null && ok "frontmatter: quoted hint passes" || bad "frontmatter: good.md should pass"
  out=$(bash "$REPO_DIR/scripts/check-frontmatter.sh" "$FIX/frontmatter/bad-hint.md"); [ $? = 1 ] && ok "frontmatter: #108's unquoted hint fails" || bad "frontmatter: bad-hint.md should fail"
  expect "frontmatter: parse error is explained" "$out" "not valid YAML"
  out=$(bash "$REPO_DIR/scripts/check-frontmatter.sh" "$FIX/frontmatter/list-hint.md"); [ $? = 1 ] && ok "frontmatter: list-shaped hint fails" || bad "frontmatter: list-hint.md should fail"
else
  echo "  ⚠ ruby not found — skipped frontmatter tests"
fi

[ "$FAILS" -eq 0 ] && exit 0 || exit 1
