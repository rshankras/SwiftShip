---
description: Autonomously run plan→build→verify across remaining phases
allowed-tools: Read, Write, Edit, Bash, Task, Glob, Grep, AskUserQuestion
argument-hint: "[start-phase] [--to N] [--yes]"
---

# Autonomous Multi-Phase Build

Drive the project forward by running the full **plan → build → verify** cycle
across multiple roadmap phases without stopping after every one. This is the
unattended counterpart to running `/apple:plan`, `/apple:build`, and
`/apple:verify` by hand for each phase.

It is deliberately conservative: it pauses for anything that needs a human
decision (manual tasks, blockers, Critical review findings, failed
verification) and stops before the irreversible release phases unless you tell
it otherwise.

## Arguments

- `$1` / start-phase — phase number to start from. Default: current phase from `STATE.md`.
- `--to N` — last phase to run (inclusive). Default: **Phase 5 (Testing)**. Phases 6–7 (Pre-Release, Submission) are heavily manual and irreversible, so they are excluded unless explicitly requested with `--to 6` / `--to 7`.
- `--yes` — skip the between-phase confirmation checkpoints and run straight through to the end boundary. Safety pauses still apply: manual tasks, blockers, the early foundation checkpoint, and critical-path changes.

## Prerequisites

**Model check (execution tier):** apply
`~/.claude/swiftship-templates/_conventions/MODEL-TIERS.md`. This is the
longest-running command in SwiftShip, so it is the one place the check asks
instead of just noting: if the session is on a premium model, AskUserQuestion
**once** before starting — recommend switching (`/model sonnet`, then re-run)
or continue on the current model. Skip silently if the file is absent; `--yes`
does not skip this question (it is a cost gate, not a phase checkpoint).

Read required files:
```
Read: .planning/APP.md
Read: .planning/ROADMAP.md
Read: .planning/STATE.md
```

Optional (applied if present):
```
Read: .planning/PREFERENCES.md
Read: .planning/CRITICAL.md      # paths that always pause (via /apple:build Step 4c)
```

If `ROADMAP.md` or `STATE.md` is missing:
```
⚠️ No roadmap found. Run /apple:roadmap first to create the phase plan.
```

## Safety Model — When Autonomous PAUSES

Stop and hand control back to the user whenever any of these occur. Always
explain why, then wait.

| Trigger | Action |
|---------|--------|
| A `manual` task is reached during build | Surface the task instructions, wait for the user to reply "done" before continuing (same as `/apple:build`). |
| A task fails verification or the build breaks | Stop. Report the failure and the failing output. Do not advance phases. |
| The phase-end quality gate finds **Critical** issues that can't be auto-fixed | Stop. Summarize the findings from `.planning/REVIEW.md`. |
| A blocker is written to `STATE.md` | Stop and surface it. |
| `PREFERENCES.md` is missing for a phase that has meaningful architecture choices (typically Phase 1) | Pause and recommend `/apple:discuss [phase]`, or proceed on SwiftShip defaults if the user says so. |
| **Early foundation checkpoint** — the first 1–2 tasks of a foundation phase are done (see Step 2.3) | Pause for a human look at the data model / interfaces before more code builds on them. **Not skipped by `--yes`.** |
| Plan's **second opinion disagrees** on a high-stakes task (`<second-opinion verdict="plan-worse" resolved="pending">`) | Before building that phase, show both approaches side by side and ask which to use (`/apple:plan` *Second opinion*, step 4). **Not skipped by `--yes`.** |
| A task changes a path listed in `.planning/CRITICAL.md` | Pause before committing and show the diff (`/apple:build` Step 4c). **Not skipped by `--yes`.** |
| End boundary reached (`--to N`, or default Phase 5) | Stop with the wrap-up message. |
| About to enter Phase 6 or 7 without explicit `--to` | Stop. These are release phases — require explicit opt-in. |

Never auto-run `/apple:submit`, never push, and never make irreversible App
Store Connect changes from this command.

## Process

### 1. Determine the Phase Range

- Start phase = `$1` if provided, else the current phase from `STATE.md`.
- End phase = the `--to N` value if provided, else `min(5, last phase in ROADMAP.md)`.
- Build the ordered list of phases to run. If start > end, report nothing to do.

Show the plan before starting:
```
🤖 Autonomous run

Phases queued: [start] → [end]
  Phase [start]: [name]
  ...
  Phase [end]: [name]

Mode: [checkpoint between phases | --yes straight-through]
Pauses for: manual tasks, blockers, Critical review issues, failed verification,
            foundation checkpoint, critical-path changes (CRITICAL.md),
            plan second-opinion disagreements.
Stops before: Phase 6+ (release) unless --to says otherwise.
```

If not `--yes`, confirm with `AskUserQuestion` ("Start autonomous run?") before proceeding.

### 2. For Each Phase in Range

Run this cycle. Treat each step as if the user had invoked the corresponding
command — follow that command's logic exactly.

1. **Preferences check.** If `PREFERENCES.md` covers this phase, apply it. If the
   phase has significant architecture decisions and no preferences exist, follow
   the Safety Model (pause or use defaults).

2. **Plan** — execute the `/apple:plan [N]` logic. Generate `.planning/PLAN.md`
   for this phase, applying preferences and the conditional generator selection.
   Unclear spec items are not asked mid-run: plan records its safest reading
   as `source="assumed"` in `<spec-clarifications>`. A second-opinion
   disagreement is recorded `resolved="pending"` and paused on before
   building (Safety Model).

3. **Build** — execute the `/apple:build` logic. Work through every pending task
   in order, spawning the matched agents (bare names; retry as `apple:<name>`
   on "Agent type not found" — plugin installs namespace agent types),
   running per-task verification **yourself** (build/test/screenshot checks
   are executed by this run after each spawn returns — a builder agent's
   self-report is never accepted as evidence; see `/apple:build` Step 4),
   updating `STATE.md`, and committing after each task. This includes the
   **phase-end quality gate** (`/apple:review`): fix Critical/High inline;
   backlog Medium/Low. If a `manual` task is hit, pause per the Safety Model.
   Critical-path tasks pause per `/apple:build` Step 4c.

   **Early foundation checkpoint.** Mistakes in the data model, the core
   interfaces, or the architecture are cheap after one task and a rewrite
   after ten. A phase is a *foundation phase* when it is Phase 1 or 2 of a
   new-app roadmap, or when any of its tasks creates/changes `@Model` types,
   persistence, sync, or a core service protocol (e.g. tasks matched to
   `swiftdata-architecture`, `persistence-setup`, `cloudkit-sync`). In a
   foundation phase, after the **first task that touches the model or
   architecture** is committed — or after the second task, whichever comes
   first — pause:
   ```
   🧱 Foundation checkpoint — Phase [N]

   Built so far: [task names]
   Key types: [new/changed @Model types, protocols, services — name + file]
   [git diff --stat since the phase started]

   Everything else in this phase builds on these. Look now: fixing the
   model later means redoing every task on top of it.
   ```
   `AskUserQuestion`: **Continue** / **Stop run** (to adjust by hand, or
   re-plan the phase). One checkpoint per foundation phase. **Not skipped by
   `--yes`** — it is a safety pause, not a phase checkpoint.

4. **Verify** — execute the `/apple:verify [N]` logic **through an
   independent verifier**: spawn a fresh `swift-generalist` (bare name; retry
   `apple:swift-generalist`). Give it APP.md / RELEASE.md and the phase's
   ROADMAP.md entry **first**, and have it write its own list of what the
   spec promises before it reads PLAN.md (verify Steps 1–2: spec first,
   then trace each promise to a criterion and its proof). Then it runs the
   build + test suite and the deliverables checklist, reporting PASS/FAIL
   per item with the command output as evidence. Spec gaps count like any
   other finding. The context that
   just built the phase grading its own output is the same trust gap
   `/apple:build` Step 4 closes for tasks — reopened at phase scope. Write
   the verifier's findings to `.planning/VERIFICATION.md`. If agents can't
   spawn (degraded environment), verify inline and record
   `verifier: inline (degraded)` in VERIFICATION.md.
   Unattended rules: attempt the run-and-screenshot handoff (RUN-AND-SHOT)
   for UI checks so rendered frames replace human eyes where possible. Run the
   flow tests from every phase so far (verify 3.2b): a flow that fails twice
   is a FAIL and stops the run, even when an earlier phase built it. UAT
   checks that genuinely need a human are recorded in VERIFICATION.md as
   `NOT RUN (unattended)` — never marked passed. Every automated check must
   PASS: a FAIL stops the run per the Safety Model; a PARTIAL whose only gaps
   are `NOT RUN (unattended)` items continues, with those items surfaced in
   the phase recap and again at the next checkpoint so a human runs them.

5. **Phase summary** — print a short recap (tasks completed, files changed,
   quality-gate counts, verification result, and any `source="assumed"` spec
   answers for a person to confirm) and update `STATE.md` to mark the
   phase completed. The verify step wrote `.planning/REVIEW-GUIDE.md`
   (verify Step 6b); name it in the recap as the one page to read.

### 3. Between-Phase Checkpoint

Unless `--yes` was passed, after each phase ask with `AskUserQuestion`:
```
✅ Phase [N] complete: [name]
   Tasks: [n] · Files: [n] · Critical: 0 · Verification: PASS

Continue to Phase [N+1]: [next-name]?
```
Options: **Continue** / **Pause here** / **Stop run**. With `--yes`, continue
automatically but still print the recap.

### 4. Stop Conditions

End the run when any of these is true:
- All queued phases complete (reached the end boundary).
- A Safety-Model pause was triggered and the user chose to stop.
- The user selects "Pause here" / "Stop run" at a checkpoint.

## Output

This command does not create a new planning file — it drives the existing ones:
- `.planning/PLAN.md` (regenerated per phase)
- `.planning/STATE.md` (progress, decisions, blockers)
- `.planning/REVIEW.md` (quality gate per phase)
- `.planning/VERIFICATION.md` (per-phase UAT)
- `.planning/REVIEW-GUIDE.md` (one-page summary of the last verified phase, for a person)
- Git commits per completed task

## Completion Message

Before printing the completion message, log the run (fields and rules: `~/.claude/swiftship-templates/_conventions/USAGE-LOG.md`; skip silently if the script is absent):

```bash
bash ~/.claude/swiftship-templates/_scripts/usage-log.sh cmd=autonomous outcome=[…] tasks=[done/total] model=[…]
```

```
🎉 Autonomous run finished

Phases completed: [start] → [last-completed]
  ✅ Phase [n]: [name] — [tasks] tasks, Verification: PASS
  ...

Totals:
- Tasks completed: [count]
- Files created/modified: [count] / [count]
- Commits: [count]
- Quality gate: 🔴 [crit] 🟠 [high] 🟡 [med] 🟢 [low]

Stopped because: [reached end boundary | manual task | blocker | Critical issue | foundation checkpoint | critical-path change | user paused]

Read first: .planning/REVIEW-GUIDE.md: the last phase on one page, ending with what you need to decide

Next steps:
- [If stopped early] Resolve the item above, then re-run /apple:autonomous to continue.
- [If reached Phase 5] Run /apple:plan 6 to begin Pre-Release, or /apple:testflight.
```
