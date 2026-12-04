# siedler-agent

**Deadline (the user's only target): the Siedler port must be finished by 2026-11-12.** No extra money: only the
existing Claude subscription, the free DeepSeek agents and these GitHub Actions runners; no job may hold a runner while
it waits.

Runs [OpenCode](https://opencode.ai) on GitHub's public runners to work on private repositories.
Triggered by `/opencode <task>` comments from the owner only. Results go exclusively as branches /
draft PRs to the private repos; this repo contains only the workflow, and comments contain only short summaries.

## Starting xc runs by issue label (2026-11-21)
When push or workflow_dispatch is blocked, an issue opened by the owner starts exactly one run; the result comes back
as a comment (counts and verdicts only) and the issue is closed:
- `xc-try`: title `[xc-try <sim-rs ref>] ...` (options `[xc-scenarios a,b]`, `[xc-turns N]`, `[xc-runs ...]`,
  `[xc-skip 0]`), workflow `xc-try.yml`.
- `xc-hand`: title `[xc-hand <sim-rs ref> <FN_KIND,FN_KIND> [sim-rs PR]]`, workflow `xc-hand.yml`; verifies the kinds,
  runs the regression check and squash-merges the PR into `clean/integration` on PASS.
  `[xc-direct]` or `[xc-direct <scenario>,...]` in the title uses the direct-call check (kinds no recording calls;
  default scenarios bc, combat, economy), `[xc-drive FN_<method>,...]` adds the methods drive mode calls,
  `[xc-max N]` the objects per method (drive: samples), `[xc-args <hex>,...]` the stack words, `[xc-free]` calls on a
  zeroed scratch object where no live object holds the kind.
- `xc-census`: workflow `census-start.yml`, exactly one census (`[no-workers]` in the title skips the worker wave).
  Never started automatically.

## Live data and self-merge gate (2026-10-16)
- `data-v2` (private `siedler-data`) now also carries `newfix.tzst`: the extra Codex box fixtures/images
  (ai-long, late-ai, late-economy, camp-crawford, map-winterisland, combat-waves/big/long), extracted to `/opt/s5/data/newfix`.
  `s5-live.sh` covers every Codex live gate (`$S5_GATE_FIXTURES`).
- `scripts/s5-gate.sh <pr> [--dry-run]` (Opus decision 2026-10-18): DeepSeek may squash-merge its own `agent/*` PR into
  `clean/integration` only if s5verify builds, `crates/s5clean` tests pass (bit-exact unit tests), NO fixture of the live
  matrix diverges earlier (no "Port:" exception), no `hard` path of `scripts/muse-claims.txt` (recomp/, oracle/, s5verify/s5diff,
  .github/) is touched, no fresh (<6 h) Opus/Codex `LANE-CLAIM` line on the board names a touched file (`scripts/lane-claims.py`),
  and, when a `soft` path (former claimed area, e.g. economy/, world/commands.rs) is touched, at least one frontier moves later.
  Opus 2026-10-18 20:40: a source-free scenario/coverage/fixture PR merges only with a body line `New-code-path: ...` or
  `New-unmodelled: ...` (pure stay-IDENTICAL extensions no longer merge); a frontier PR (`Diverge ...` title or `Frontier-fixture:`
  line) needs `live <fixture>: before turn X -> after turn Y` in its body.
  Runs inline in `opencode.yml` and manually via `muse-gate.yml`/`gate.yml`.
  Never targets main.
- `scripts/close-stale-drafts.sh [--dry-run]` + `stale-drafts.yml` (hourly): closes siedler-sim-rs draft PRs older than 48 h that are
  conflicted or were gate-measured without moving a boundary (comment with reason; branches kept; opus/codex/haiku heads and
  non-clean/integration bases never touched).

## Independent domain fleet

The approved v2 rollout replaces the fixed frontier/planner quota with continuing domain ownership across all
29,723 logic obligations. Workers use the 300-minute job budget, submit each package independently, then take
another package in the same domain. Codex and Opus are optional contributors. The existing strict merge gate
remains mandatory. See [operation, verification and rollback](docs/FLEET_V2.md).

The repository variable `FLEET_V2_ENABLED` switches between v2 and the preserved legacy refill path. Existing
jobs are never canceled. No model or provider-refusal workaround is part of the switch.

## BC Full replay observation

Run **Replay observation** with the SHA of a reviewed simulation commit that contains the observer
(from [simulation PR #2228](https://github.com/Kofi55533/siedler-sim-rs/pull/2228)).
The `quick` job compares the first 32 ticks. The `full` job starts at the original image and reports the
first observed difference. Run both in parallel with `both`. The full check accepts the documented BC Full
finding at turn 6842 or a later first difference. An earlier turn or a changed finding at turn 6842 needs review.
The `gate-baseline` workflow also accepts an optional `observation_commit` in `remeasure` mode to
run the full comparison alongside the map matrix. The observation is opt-in.

The workflow reuses the private BC Full start image, recorded commands and reference trace from the
[observation release](https://github.com/Kofi55533/siedler-sim-rs/releases/tag/observation-bc-full-8d4a7e5aedb25f125346d22dc2315556847368f7).
The Clean-only jobs use the committed game configuration. They build the Rust `observe` example and keep detailed
diagnostics on the runner. For local diagnostics, download the start bundle and reference trace and run the example as described in the
[simulation observation guide](https://github.com/Kofi55533/siedler-sim-rs/blob/8d4a7e5aedb25f125346d22dc2315556847368f7/docs/clean/OBSERVATION.md).
Regenerate the input bundle and reference together if the reference engine or BC Full fixture changes.
