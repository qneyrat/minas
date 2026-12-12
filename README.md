# minas

A lean, native-first agent kit for Claude Code. It rides Claude Code's built-in
plan mode, subagents, skills, and permissions, and adds only what the native flow
is missing: a **rigorous, scored clarify phase** before any planning or code, plus
a thin **visibility layer** that surfaces the mode, the tasks, and the live diff.

One skill, six agents, a settings file, and a small visibility layer (one
statusline + one capture hook). The hook only mirrors session state into
`~/.claude/.minas-state/` for the statusline to read — no orchestration, no state
machine driving the flow.

## Why

Most agent kits reimplement, in custom hooks and state machines, capabilities
that Claude Code now ships natively — plan mode, isolated-context subagents,
skills, `AskUserQuestion`, permission gating. minas keeps a single thin layer
and leans on the native machinery for everything else:

- Every session starts in **native plan mode (read-only)** — set by
  `permissions.defaultMode: "plan"` in `.claude/settings.json`. No write, edit,
  or mutation can happen until you approve leaving plan mode.
- `/clarify` runs a Socratic, **one-question-at-a-time** loop with **weighted
  ambiguity scoring** until the idea is clear enough to plan.
- The clarified spec hands off through the native **ExitPlanMode** gate — the
  approval *is* the bridge; there's no custom approval step.

## Flow (three gates, one native approval)

```
[plan mode, read-only — from session start]
  explore  →  clarify (scored Q&A loop)  →  ExitPlanMode (spec)
                                                  │ user approves + switches mode
                                                  ▼
[out of plan mode]        planner  →  executor  →  reviewer   (debugger on bugs)
```

The whole left side is read-only: explore gathers facts, clarify interviews and
scores, and the spec is crystallized **in context** — nothing touches disk.
Only after you approve `ExitPlanMode` does the spec get written and execution begin.

## The clarify gate

`/clarify "<vague idea>"` runs the scored interview:

1. **Threshold** — resolves `clarify.ambiguityThreshold` (default `0.2`) and prints it.
2. **Explore first** — detects greenfield vs brownfield via `Explore`; never
   asks you a fact the code already reveals.
3. **Topology** — enumerates 1–6 independent components and locks the list.
4. **Interview loop** — each round targets the weakest `(component, dimension)`
   pair (Goal / Constraints / Success-criteria / Context), asks one question,
   then scores via `minas-clarify-scorer` and reports the ambiguity table.
5. **Challenge modes** — Contrarian (round 4+), Simplifier (round 6+),
   Ontologist (round 8+ if still ambiguous), once each.
6. **Crystallize** — assembles the spec in context once ambiguity ≤ threshold.
7. **ExitPlanMode** — presents the spec for approval. On approval, writes
   `specs/clarify-{slug}.md` and hands off to `minas-planner`.

Ambiguity is `1 − Σ(dimension × weight)`:
- greenfield: `goal·0.40 + constraints·0.30 + criteria·0.30`
- brownfield: `goal·0.35 + constraints·0.25 + criteria·0.25 + context·0.15`

## Visibility layer

A thin layer makes the state of the flow visible at a glance, without changing how
it runs. It is wired through `.claude/settings.json` and installed with the kit.

- **Mode badge** — the statusline leads with a prominent badge: `◆ PLAN` (read-only,
  the default at every boot), `● EXEC`, `▲ ACCEPT`, or `⚠ BYPASS`. You always know
  whether writes can happen.
- **Task tracker** — when a `TodoWrite` list is active, the statusline shows
  `☑ done/total ▶ current task` and updates as work progresses.
- **Live git diff** — a second statusline line shows `Δ N files +x −y` and the changed
  file names, refreshed after each assistant message — the diff grows as Claude edits.
- **Loop back to plan mode** — a `.claude/rules/` instruction tells Claude to call
  `EnterPlanMode` once the current spec is implemented **and verified**, reopening the
  read-only gate for the next cycle (you approve the switch natively).

How it works: the statusline stdin exposes neither the permission mode nor the todos,
so a single capture hook (`.claude/hooks/minas-capture.sh`, on `UserPromptSubmit` /
`PostToolUse` / `Stop`) mirrors `permission_mode` and the todo list into per-session
files under `~/.claude/.minas-state/`, which the statusline reads. The hook writes
state and exits silently — it never blocks a tool or drives the flow. State files are
session-scoped and auto-pruned after two days; nothing is written into your repo.

## Agents

Each runs in its own context window with restricted tools. ACCS-style
`Use when…` frontmatter, OMCC-style hard-boundary bodies — every agent carries
an explicit "NOT responsible for X" boundary.

| Agent | Model | Role |
|---|---|---|
| `Explore` | haiku | read-only codebase recon (cites `path:line`); overrides the built-in `Explore` |
| `minas-clarify-scorer` | opus | weighted ambiguity scoring (strict JSON) |
| `minas-planner` | opus | 3–6 step implementation plan |
| `minas-executor` | sonnet | implements the approved plan, no re-scope |
| `minas-reviewer` | sonnet | pre-PR quality gate (proposes, doesn't rewrite) |
| `minas-debugger` | sonnet | root-cause debugging |

### Why `Explore` overrides the built-in

In plan mode, Claude Code delegates broad codebase research to its built-in
`Explore` subagent, which runs on the session's model (Opus on a Claude
subscription), not on `minas-explore`. Measured on a real repo: on a broad
planning request, two built-in `Explore` runs did about half of the session's
Opus work. A project agent named `Explore` replaces the built-in one, so minas
ships its scout under that name, pinned to haiku: plan-mode research and
`/clarify` both use it.

Upgrading from 0.2.x: the installer does not delete files, so remove the old
`.claude/agents/minas-explore.md` from your project by hand.

### Optional: `opusplan` for the main session

The agents above pin their own models, but the main session runs on whatever
model you picked. `opusplan` matches the minas flow: Opus while in plan mode
(explore, clarify, spec), Sonnet once you approve `ExitPlanMode` and the session
mostly orchestrates the executor and reviewer.

Not set by the kit on purpose: a `model` key in the project's
`.claude/settings.json` would override your user-level model in every project
where minas is installed. Two ways to opt in:

- **Globally**: run `/model opusplan` inside Claude Code. The choice is saved to
  your settings, so it becomes your default everywhere, not just with minas.
- **Per project**: add `"model": "opusplan"` to `.claude/settings.local.json`
  (personal, not committed, so it doesn't apply to teammates).

## Install

Requires Node.js ≥ 20 (for the resolver) and Claude Code (`defaultMode: "plan"`
verified on v2.1.153).

From a local checkout, `cd` into your target project and run the installer:

```bash
cd /path/to/your-project
/path/to/minas/install.sh
```

It copies the skill, the six agents, the visibility layer (statusline + capture
hook + the loop rule), and `settings.json`. If your project already has a
`.claude/settings.json`, it is **deep-merged**: your keys win on conflicts and the
privacy `deny` patterns are unioned, so nothing you set is lost.

> If your project already defines its own `statusLine`, the merge keeps yours, so
> the mode badge / task / diff line won't appear — point your statusline at
> `.claude/statusline.sh` (or borrow its segments) to get them.

## Configuration (`.claude/settings.json`)

```json
{
  "permissions": {
    "defaultMode": "plan",
    "deny": ["Read(.env*)", "Read(**/credentials*)", "Read(**/*secret*)"]
  },
  "clarify": { "ambiguityThreshold": 0.2, "maxRounds": 20 }
}
```

`clarify` is not a Claude Code setting: the `minas:clarify` skill reads it itself,
so Claude Code does not validate it.

- `defaultMode: "plan"` — read-only at every session start. ⚠️ If your project
  already sets a different `defaultMode`, the merge preserves it, so set it to
  `"plan"` yourself to get read-only-at-boot.
- `clarify.ambiguityThreshold` — the gate; clarify won't crystallize until
  ambiguity drops at or below it.
- org-wide *managed settings* can override `defaultMode`.

## Layout

```
minas/
  .claude/
    settings.json
    skills/clarify/SKILL.md       # the minas:clarify gate
    agents/explore.md             # Explore override (haiku)
    agents/minas-*.md             # 5 minas agents
    rules/minas-loop.md           # loop back to plan mode when dev is done+verified
    rules/minas-analysis-to-plan.md  # propose a plan after an actionable analysis
    hooks/minas-capture.sh        # mirrors mode + todos into ~/.claude/.minas-state/
    statusline.sh                 # mode badge · tasks · live git diff
  specs/                          # clarify outputs (written post-approval)
  manifest.json                   # include / merge / copyIfMissing
  resolve-manifest.mjs            # zero-dep glob resolver
  install.sh                      # local-source installer
```
