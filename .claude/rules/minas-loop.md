# minas — return to plan mode when a dev cycle is done

minas runs every session from a read-only plan-mode gate (`permissions.defaultMode: "plan"`).
Close the loop on the same gate:

- **When the development for the current spec is complete *and verified*** — the approved plan
  is fully implemented, the reviewer pass / tests are green, nothing is left mid-task — call the
  **`EnterPlanMode`** tool to reopen the read-only gate before the next cycle.
- **"Verified" means**: every check listed in the approved plan's verification section was
  actually executed and passed — not approximated by syntax checks or grep. If the plan says
  "trigger a TodoWrite and inspect the state file", do that. Skipping a named check is not
  verification.
- **Timing**: call `EnterPlanMode` in the **same response** where the last check confirms pass —
  never in a separate follow-up turn.
- Do this **only when work is genuinely finished and checked**, never in the middle of a task and
  never as a way to pause on an error (use the debugger flow for bugs).
- The transition to plan mode is the user's to approve — `EnterPlanMode` requests their consent.
  Don't try to force the mode any other way; a hook cannot change the permission mode.

This is the natural end of the minas flow: `planner → executor → reviewer →` back to plan mode,
ready to `explore` / `clarify` the next change.
