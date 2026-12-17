# Usage Log Convention

A local-only ledger of SwiftShip command runs, used to decide what to improve
(`/apple:usage` reads it into a report — named for this ledger, distinct
from app-analytics commands like `/apple:learn-from-store`). **Nothing ever
leaves the machine.** No PII, no app content, no secrets — timestamps, command names,
counts, and enums only. Users can delete the ledger or stop writing it at any
time with no effect on SwiftShip.

## The ledger

- File: `~/.claude/swiftship-usage.jsonl` — one JSON object per line, append-only.
- Two event types share it:
  - `"event": "invoke"` — written automatically by the hook
    (`hooks/swiftship-usage-log.sh`). Registered on **both**
    `UserPromptSubmit` (commands the user types that are expanded
    client-side) and `PostToolUse` on the Skill tool (commands Claude invokes
    itself, plus harness versions that route typed commands through Skill).
    A given invocation matches exactly one shape; the `via` field records
    which: `"typed"` or `"skill"`. The split matters because frontmatter
    `model` pins only apply on the typed/expanded path — a Skill-routed
    command body executes inside the already-running turn on the session
    model (see MODEL-TIERS.md), so `via` is how `/apple:usage` explains
    tier drift on pinned commands. Zero token cost.
    Registration paths: **plugin installs auto-register it** via the plugin's
    `hooks/hooks.json` (disable with `/plugin disable apple`); **manual
    installs are opt-in** — `install.sh` prints the settings.json snippet but
    never edits settings.
    Invoke line shape: `{ts, event: "invoke", cmd, project, via}` (lines
    written before the `via` field existed simply omit it).
  - `"event": "outcome"` — written by workflow commands at completion (below).

## Which commands log an outcome

Multi-step workflow commands: `build`, `review`, `plan`, `autonomous`,
`verify`, `bugfix`, `test`, `ship`, `submit`. One-shot info commands
(`help`, `progress`, `ideas`) do not log.

## How to write it

At the completion step, run the script once, whether the run succeeded or not.
Never write to the file by hand: hand-written lines drifted into different
field names, and `/apple:usage` couldn't read them.

```bash
bash ~/.claude/swiftship-templates/_scripts/usage-log.sh \
  cmd=build phase=3 outcome=completed tasks=4/4 model=sonnet-5-5 \
  agent.swift-generalist=3 agent.swiftui-builder=1
```

It adds the time, project and SwiftShip version itself. If it refuses the
line (exit 2), it says which field is wrong: correct it and run it once more,
then carry on either way. Script absent → skip silently.

## Fields

`usage-log.sh --fields` prints them all with the values they accept; the
script is the only definition. Leave out any field that doesn't apply, and any
check that didn't run: a 0 means "checked, found none".

- `outcome` is how the **run** ended; `result` (verify) is what it **found**.
  A verify that finished and found a broken feature is
  `outcome=completed result=fail`.
- `model` is the session model from the system prompt that the command itself
  ran on. Subagents are recorded through `agent.NAME`.
- `agent.NAME:opus` is a spawn with a per-call model override (see
  MODEL-TIERS.md "Per-spawn overrides").
- `degraded=no-agents`: pinned agents were unavailable (see
  AGENT-VENDORING.md). Pair it with `outcome=partial` for review.

**`blocked` vs `partial`:** a run that stops **waiting on something** — a
manual task, a Critical finding, a broken build — is `blocked` (+ `blocked_on`),
even if tasks completed first (`tasks` carries the progress). `partial`
is for runs that **finished** but delivered less than full capability (e.g. a
degraded review). A build paused on a manual task is `blocked`/`manual-task`,
never `partial`.

## Rules

1. Logging must never block or fail the task — if the write errors, continue
   silently.
2. Commands must work when this file or the ledger is absent (zero-install
   rule).
3. Never log file paths, app names beyond the project basename, code, or user
   text — schema fields only.
