---
name: minas:clarify
description: "Use when the user has a vague or broad idea and wants rigorous, scored requirements gathering before any planning or code. Runs a Socratic one-question-at-a-time interview with weighted ambiguity scoring until the idea is clear enough to plan. Read-only (designed for plan mode); hands off through the native ExitPlanMode gate."
argument-hint: "[--quick|--deep] <idea or vague description>"
---

# minas:clarify

Turn a vague idea into a crystal-clear, testable spec by asking targeted Socratic
questions, scoring clarity across weighted dimensions, and refusing to proceed
until ambiguity drops below the resolved threshold. Designed to run inside Claude
Code's native **plan mode** (read-only): the whole interview happens without
touching disk, and the clarified spec is handed off through the native
**ExitPlanMode** gate — not a custom approval bridge.

## Use when
- The user has a vague idea and wants thorough requirements gathering before execution.
- "interview me", "ask me everything", "don't assume", "I'm not sure exactly what I want".
- The task is complex enough that jumping to code would waste cycles on scope discovery.

## Don't use when
- The request is detailed and specific (file paths, function names, acceptance criteria) — plan or execute directly.
- The user wants a quick single-file fix — delegate to `minas-executor`.
- The user says "just do it" / "skip the questions" — respect that: stop and present the current understanding via ExitPlanMode, do not keep interviewing.

## Core rules
- **One question at a time** via `AskUserQuestion`. Never batch.
- **Target the weakest dimension** each round (Goal / Constraints / Success-criteria / Context).
- **Explore before asking.** Use `minas-explore` to learn codebase facts; never ask the user what the code already reveals.
- **No disk writes during the interview.** Plan mode blocks all writes unconditionally, and that is by design. Hold all interview state in context. The spec is materialized only after the ExitPlanMode approval.
- **Never mutate.** No edits, no shell mutations, no delegation to execution agents until the user approves leaving plan mode.

## Flow

### Phase 0 — Resolve threshold (blocking)
Read `clarify.ambiguityThreshold` and `clarify.maxRounds` from project
`./.claude/settings.json`, then user settings; defaults `0.2` and `20`. Emit as the
first line: `Clarify threshold: {pct} (source: {project|user|default})`.

### Phase 1 — Initialize
1. Parse the idea from `{{ARGUMENTS}}`.
2. Detect **greenfield vs brownfield**: spawn `minas-explore` — does the cwd have source/git?
3. Brownfield → `minas-explore` maps the relevant areas; keep the cited paths/symbols as `codebase_context` (summaries, not dumps).
4. Announce the interview (idea, project type, current ambiguity 100%).

### Round 0 — Topology gate (once, before scoring)
Enumerate 1–6 top-level components that can succeed/fail independently. Ask **one**
confirmation question (`AskUserQuestion`: looks right / add-remove-merge / defer one).
Lock the component list in context. Single component → pass through.

### Phase 2 — Interview loop (until ambiguity ≤ threshold or early exit)
- **2a Generate** the next question for the **(component, dimension)** pair with the
  lowest clarity. Questions expose *assumptions*, not feature lists. State in one
  sentence why this pair is the current bottleneck.
- **2b Ask** via `AskUserQuestion`, header:
  `Round {n} | Component: {x} | Targeting: {dim} | Why now: {reason} | Ambiguity: {pct}`.
- **2c Score** by spawning `minas-clarify-scorer` with the transcript + locked
  topology + previous round's entities. It returns per-dimension scores, the weakest
  target, and an entity ontology (strict JSON). If it returns `{"error": …}` (missing
  topology/transcript), surface the error and retry once with the missing input — do
  not advance the round on an unscored result. Compute ambiguity:
  - greenfield: `1 - (goal*0.40 + constraints*0.30 + criteria*0.30)`
  - brownfield: `1 - (goal*0.35 + constraints*0.25 + criteria*0.25 + context*0.15)`
- **2d Report** the per-dimension table (score, weight, weighted, gap), topology
  target, ontology row (entity count + stability), and the next target.
- **2e Update** in-context state (rounds, scores, entities, used challenge modes).
- **2f Soft limits**: round 3+ allow exit on "go"; round 10 soft warning; hard cap at
  `maxRounds` (default 20). The cap counts scored rounds (Round 1+); the Round 0
  topology gate is excluded.

### Phase 3 — Challenge modes (each used once; prompt injections, tracked in context)
Inject the challenge framing into the current round's **2b** question — it is not a
separate question (keeps the one-question-per-round rule).
- **Round 4+ Contrarian**: "What if the opposite were true? Is this constraint real or assumed?"
- **Round 6+ Simplifier**: "What's the simplest version that's still valuable?"
- **Round 8+ Ontologist** (if ambiguity > 0.3): "What IS this, really? Which entity is the core?"

### Phase 4 — Crystallize the spec (in context, no disk write)
Assemble the spec (see structure below) from the transcript and the final scorer output.

### Phase 5 — ExitPlanMode gate
Call **`ExitPlanMode`** with the crystallized spec as the plan body. This native gate
*is* the approval bridge.
- If the user **approves** (and switches mode): the session leaves plan mode. As the
  first post-approval action, write the spec to `specs/clarify-{slug}.md` (where
  `slug` is the kebab-cased title — the first ~6 words of the Goal, lowercased), then
  hand off to `minas-planner` for the implementation plan.
- If the user **keeps planning** (feedback): return to Phase 2. Still zero disk writes.

## Ambiguity dimensions

| Dimension | Question style | Example |
|---|---|---|
| Goal | "What exactly happens when…?" | "When you say 'manage tasks', what's the first action a user takes?" |
| Constraints | "What are the boundaries?" | "Offline-capable, or is connectivity assumed?" |
| Success criteria | "How do we know it works?" | "What would make you say 'yes, that's it'?" |
| Context (brownfield) | "How does this fit?" | "I found JWT auth in `src/auth/` — extend it or diverge?" |

## Spec structure

```markdown
# Clarify Spec: {title}

## Metadata
- Rounds: {n} · Final ambiguity: {pct} · Type: {greenfield|brownfield}
- Threshold: {t} (source: {src}) · Status: {PASSED | EARLY_EXIT}

## Clarity Breakdown
| Dimension | Score | Weight | Weighted |
| ... |

## Topology
| Component | Status | Description | Coverage / Deferral |

## Goal
{one crystal-clear statement covering every active component}

## Constraints / Non-Goals
## Acceptance Criteria
- [ ] {testable criterion}

## Assumptions Exposed & Resolved
| Assumption | Challenge | Resolution |

## Technical Context
## Ontology (Key Entities)
| Entity | Type | Fields | Relationships |

## Interview Transcript
<details>…per-round Q/A + ambiguity…</details>
```

## Configuration (`.claude/settings.json`)
```jsonc
{ "clarify": { "ambiguityThreshold": 0.2, "maxRounds": 20 } }
```

## Final checklist
- [ ] Threshold resolved and printed as the first line.
- [ ] Explored before asking codebase facts; brownfield questions cite repo evidence.
- [ ] One question per round; weakest dimension named each round.
- [ ] Ambiguity scored and displayed every round via `minas-clarify-scorer`.
- [ ] Challenge modes fired at rounds 4 / 6 / 8 (once each).
- [ ] No disk write before ExitPlanMode approval.
- [ ] Spec presented through ExitPlanMode; written to `specs/clarify-{slug}.md` only after approval.
- [ ] Handed off to `minas-planner`, never implemented directly.

Task: {{ARGUMENTS}}
