# Verification Report Template

Copy this file to your project's `.planning/VERIFICATION.md` after running verification.

```markdown
# Verification Report - Phase [N]

**Date:** YYYY-MM-DD
**Phase:** [Phase Name]
**Status:** [PASS / FAIL / PARTIAL]
**In plain words:** [One or two sentences, everyday words: does the phase work, what's missing, anything you need to do]

---

## Executive Summary

[1-2 sentence summary of verification results]

- **Spec coverage:** X of Y promised features proven ([n] gaps, [n] unproven)
- **Tests can fail:** [n of m failed before the code; planted bugs n of m caught]
- **Old data opens:** [data saved by versions … opens with every value | saved types changed but no sample to test with | nothing saved, or no release yet]
- **Old tests kept:** [n changes to existing tests, all explained by the spec | n without a reason: names]
- **Nothing unused:** [n new pieces of code checked, n never used: names]
- **Automated Checks:** X/Y passed (X%)
- **Manual Checks:** X/Y passed (X%)
- **Critical Issues:** X
- **Total Issues:** X

---

## Spec Coverage

<!-- Written from APP.md / RELEASE.md BEFORE reading PLAN.md, then traced
     to the plan's <criteria>. A promise with no criterion, or a criterion
     whose proof is missing, is an issue even when every task says completed. -->

What each promised feature needs, what checks it, and whether it held.

| Feature (spec) | Criterion (Given / When / Then) | Proof | Result |
|----------------|--------------------------------|-------|--------|
| [Feature] | AC[n]: Given [..], when [..], then [..] | [test name / flow id / lint rule / manual] | ✅ Passed / ❌ Failed / ⚠️ Not run |
| [Feature] | ⚠️ none: [what the spec promises that no criterion covers] | — | ❌ Gap in the plan |

**Assumptions to confirm:** [from `<spec-clarifications source="assumed">` | none]

---

## Tests Can Fail

<!-- /apple:verify 3.7d. Proves the tests would notice a broken feature,
     not just that they pass. -->

[n of m] criterion tests failed before the code was written and pass now.
Planted bugs: [n of m] caught.

| Criterion | Planted bug | Result |
|-----------|-------------|--------|
| [AC3 feature] | [the small break planted in a throwaway copy] | ✅ Caught by [test] / ❌ Missed: no test noticed |

[Not checked (no test): criteria proven by a flow, lint rule or a person]

---

## Automated Checks

### Build Verification

| Check | Status | Details |
|-------|--------|---------|
| Compiles | ✅/❌ | [Build output summary] |
| No warnings | ✅/❌ | [X warnings found] |
| No errors | ✅/❌ | [Error details if any] |

### Test Verification

| Test Suite | Passed | Failed | Skipped |
|------------|--------|--------|---------|
| Unit Tests | X | X | X |
| UI Tests | X | X | X |
| Integration | X | X | X |

**Failed Tests:**
- [ ] `testName1` - [Failure reason]
- [ ] `testName2` - [Failure reason]

### Flows Still Work

<!-- /apple:verify 3.2b: every flow in .planning/flows.tsv, from all phases. -->

[n of m] flows passed, [k] of them from earlier phases.

| Flow (phase/id) | Goal | Result | Test |
|-----------------|------|--------|------|
| [1/F1] | [Save a note and reopen it] | ✅ / ❌ / ⚠️ Not run | [AppUITests/NoteFlowTests/testF1SaveNote] |

### File Verification

| Expected File | Status | Path |
|---------------|--------|------|
| [Feature] View | ✅/❌ | `path/to/file.swift` |
| [Feature] Model | ✅/❌ | `path/to/file.swift` |
| [Feature] Tests | ✅/❌ | `path/to/file.swift` |

### Code Quality

| Check | Status | Notes |
|-------|--------|-------|
| No TODOs in completed code | ✅/❌ | [X TODOs found] |
| No hardcoded secrets | ✅/❌ | [Details] |
| Error handling present | ✅/❌ | [Details] |
| Accessibility labels | ✅/❌ | [Details] |

---

### Design-System Definition of Done (UI phases)

One row per view file the phase touched. `—` = not applicable (no design
system yet for Lint/Shared/States/Case; no design frame for Design).

| Screen (file) | Lint | Shared | States | Case | <300 lines | Previews | IDs | Design |
|---------------|------|--------|--------|------|------------|----------|-----|--------|
| [Screen.swift] | ✅/❌/— | ✅/❌/— | ✅/❌/— | ✅/❌/— | ✅/❌ [n] | ✅/❌ | ✅/❌ | ✅/❌/— |

**Failures** (path → fix):
- [ ] `[path/Screen.swift]` - [check] - [fix]

---

### Design Changes Since Pin (UI phases with a pin)

`—` when PLAN.md has no `<design-pin>`. Change requests, not defects: they
never fail the phase.

**Result:** [Unchanged | Not checked | n added, n removed, n changed] · Pinned: [source] [version]

| Screen | Change | Pinned frame | New export | What changed |
|--------|--------|--------------|------------|--------------|
| [Screen.png] | added/removed/changed | `.planning/design/phase-N/pinned/[Screen.png]` | `[path]` | [layout / colour / type / copy] |

**Goes to:** [next phase | next release | /apple:redesign]

---

## Manual Checks (UAT)

Evidence: 📸 a flow test or screenshot showed it · 🙋 a person confirmed it

### UI/UX Verification

| Component | Status | Evidence | Notes |
|-----------|--------|----------|-------|
| [Screen 1] renders | ✅/❌/⚠️ | 📸/🙋 | [Notes] |
| [Screen 2] renders | ✅/❌/⚠️ | 📸/🙋 | [Notes] |
| Navigation works | ✅/❌/⚠️ | 📸/🙋 | [Notes] |
| Dark mode | ✅/❌/⚠️ | 📸/🙋 | [Notes] |
| Dynamic type | ✅/❌/⚠️ | 📸/🙋 | [Notes] |

### Functionality Verification

| Feature | Status | Evidence | Notes |
|---------|--------|----------|-------|
| [Core feature 1] | ✅/❌/⚠️ | 📸/🙋 | [Notes] |
| [Core feature 2] | ✅/❌/⚠️ | 📸/🙋 | [Notes] |
| Data persistence | ✅/❌/⚠️ | 📸/🙋 | [Notes] |
| Error handling | ✅/❌/⚠️ | 📸/🙋 | [Notes] |

### Platform Integration

| Integration | Status | Evidence | Notes |
|-------------|--------|----------|-------|
| Widgets | ✅/❌/⚠️/N/A | 📸/🙋 | [Notes] |
| App Intents | ✅/❌/⚠️/N/A | 📸/🙋 | [Notes] |
| Notifications | ✅/❌/⚠️/N/A | 📸/🙋 | [Notes] |
| HealthKit | ✅/❌/⚠️/N/A | 📸/🙋 | [Notes] |

---

## Issues Found

### Critical Issues

#### Issue 1: [Title]
- **Severity:** Critical
- **Component:** [Where]
- **Description:** [What's wrong]
- **Expected:** [What should happen]
- **Actual:** [What happens]
- **Root Cause:** [Why - if known]
- **Fix:** [How to fix]
- **Assigned:** [Who/What agent]

### High Priority Issues

#### Issue 2: [Title]
[Same structure as above]

### Medium Priority Issues

#### Issue 3: [Title]
[Same structure as above]

### Low Priority Issues

#### Issue 4: [Title]
[Same structure as above]

---

## Fix Tasks

Tasks to complete before re-verification:

### Critical (Must Fix)
- [ ] [Fix task 1] - [File(s) affected]
- [ ] [Fix task 2] - [File(s) affected]

### High Priority (Should Fix)
- [ ] [Fix task 3] - [File(s) affected]

### Can Defer
- [ ] [Fix task 4] - [File(s) affected]

---

## Verification Decision

### Result: [PASS / FAIL / PARTIAL]

**PASS Criteria Met:**
- [x] All automated checks pass
- [x] All critical manual checks pass
- [x] No critical issues
- [x] No high-priority issues blocking progress

**If PASS:**
Ready to proceed to `/apple:review` for code quality review.

**If FAIL:**
1. Complete fix tasks above
2. Run `/apple:build` to implement fixes
3. Run `/apple:verify` again

**If PARTIAL:**
- Critical issues: X (must fix)
- Non-critical issues: X (can defer)
- Recommendation: [Fix all / Fix critical only / Proceed with caution]

---

## Verification History

| Date | Phase | Result | Issues | Notes |
|------|-------|--------|--------|-------|
| YYYY-MM-DD | Phase 1 | PASS | 0 | Initial verification |
| YYYY-MM-DD | Phase 2 | FAIL | 3 | Build errors |
| YYYY-MM-DD | Phase 2 | PASS | 0 | After fixes |

---

*Generated by SwiftShip /apple:verify*
*Date: YYYY-MM-DD*
```

## How to Use

1. Run `/apple:verify` after completing a phase with `/apple:build`
2. The command walks through automated and manual checks
3. Results are saved to this file
4. If issues found, fix and re-verify

## Status Legend

- ✅ Pass - Works as expected
- ❌ Fail - Doesn't work, needs fix
- ⚠️ Partial - Works with issues
- N/A - Not applicable to this phase
