# Sticky-session production proofs

The user requested formal proofs of sticky retention, successful fallback adoption
and restore after the weighted-ticket release. These proofs extend that release;
they do not change Makewright's accepted consumer pin or configure a live route.

## Production code and scope

`Affinity.retained/3` now uses a direct recursive lookup over the same eligible
list previously consumed by `Enum.find/2`. This avoids the unconsolidated
`Enumerable` translation dependency without narrowing the list/target contract.
Its actual translated lookup is proved to return the first matching configured
identity, or a defined `:none`, for arbitrary finite eligible pools with arbitrary
unrelated target fields (including native struct tags and weights). A retained
winner belongs to that pool. Native laws also prove that a changed configuration/
session key, an empty eligible pool and a missing binding cannot retain a target.

`Affinity.adopt/2` retains native response normalization and calls production
`Affinity.adopt_binding/2` for the state change. The latter is proved to replace
only the affinity with the normalized successful binding for arbitrary weighted
model state, independent of previous affinity and unrelated configuration/state
fields. This includes successful fallback; the initial target is not reused as
its replacement. A missing successful binding leaves state unchanged.

Native `AiReact.Slice` checkpoint callbacks delegate state transformations to
`AiReact.Checkpoint`. Context repair and token estimation remain native preparation
steps; `Conversation.replace_context/3` applies the prepared context and estimate.
The actual production projection, ordinary restore and fresh-identity restore are
proved to return defined maps and preserve affinity for arbitrary state fields,
prepared contexts and token estimates. Ordinary restore checks every status branch,
including interrupted setup/running/waiting work. A composition theorem proves
that actual projection followed by actual restore retains the original binding.

A composed native law additionally checks successful fallback adoption followed by
projection, restore and configured-target retention. Its configured fallback has
zero allocation weight: draining new assignment must not evict an existing binding.
Executable witnesses use valid typed configuration, populated native history and
interrupted work, exercising both native Slice restore adapters.

These are proofs of production functions and their composition, not a second
routing/restore model. Lean postludes contain data encodings and mathematical
specifications of first-match/membership and map lookup. They import the translated
production modules; no implementation is replaced by an axiom or expected result.

## Boundaries

The eligible pool is the pool supplied by production capability/enablement
filtering. Retention proofs do not grant authorization; each call still resolves
fresh authentication under current scope. Native configuration/response/JSON
casting, SHA-256 construction/uniformity, context normalization/token estimation,
EKV codecs and physical disk/process behavior remain integration boundaries.
The context supplied to the restore state core is arbitrary, so preservation does
not depend on an empty history or a particular token estimator result. Real socket,
streaming, credential-rotation and durable-restore tests continue to exercise the
native adapters, with no restored request replay.

The serialization review reproduced a native casting defect: valid atom IDs such
as `:""` were converted to nil, and whitespace-bearing names could be trimmed.
`Affinity.target_id` now declares `trim?: false, allow_empty?: true`; its native
string representation remains exact, including empty/whitespace/Unicode/false
atom names. A red/green regression checks native response conversion and JSON
round trips without narrowing the configured atom-ID contract.

## Required checks

The required law workflow includes `affinity_test.exs` and every Lean postlude.
Missing tools and failed proofs remain failures. Four added source mutations must
produce named proof failures: dropping eligible retention, accepting a stale key,
ignoring a successful binding and erasing affinity during restore. The original
five routing/weighted/replay/commitment mutations remain required. Mutations restore
all original production bytes and must run only while the checkout is idle.

Final local verification uses Elixir 1.19.5 / OTP 28.5.0.4, pinned Lynx
`40ca512f` / Lean 4.36.0, `ELAN_HOME=/tmp/aikido-elan`, `ERL_FLAGS='+S 4:4'`,
`MIX_ENV=test MIX_BUILD_PATH=_build/qa-security-test LYNX_CACHE=0`.

- `mix test --cover --max-cases 1 --seed 677895`: exit 0; 25 law groups,
  5 properties, 1,590 tests, zero failures; 88.5% coverage.
  Log: `/tmp/aikido-sticky-final-cover.log`.
- `mix q`: exit 0; Credo/Argus no findings; Dialyzer zero errors/skips.
  `mix docs --warnings-as-errors --no-open`: exit 0.
  Both use `MIX_ENV=dev MIX_BUILD_PATH=_build/qa-1.19`.
  Logs: `/tmp/aikido-sticky-final-{quality,docs}.log`.
- Demo `MIX_ENV=test mix test --max-cases 1` (default demo build directory):
  exit 0; 182 tests, zero failures. Log: `/tmp/aikido-sticky-final-demo.log`.
- `python3 scripts/verify_proxy_proof_mutations.py`: exit 0; all nine named
  mutations detected, all production bytes restored. After exact-ID constraints
  and the stronger arbitrary-target-field proof, repeated the four sticky checks
  with `--only sticky_retention_drop sticky_key_mismatch sticky_adoption_drop
  sticky_restore_drop`: exit 0; all detected and all five source-file hashes restored.
  Original routing/failure/weighted and checkpoint core hashes remain unchanged.
  Logs: `/tmp/aikido-sticky-mutations{,-final}.log`; full first receipt:
  `/tmp/aikido-sticky-nine-mutations.json`; final sticky receipt:
  `tmp/proxy-proof-mutations/results.json`.
- The ID conversion defect was reproduced before its fix and the exact-ID tests
  and strengthened proofs pass afterward: `/tmp/aikido-sticky-identity-{red,green}.log`.

The initial published head `f1dac15c` passed all tests/laws on Elixir 1.20, but
Elixir 1.19 CI hit an existing native HTTP fixture's 5-second observer limit while
the fixture allowed its request 10 seconds. A fresh-VM probe completed in 4,698ms,
close to that observer limit. The fixture now observes completed or failed terminal
state for up to 15 seconds and asserts completion with the original cause on
failure. Production request deadlines/retries remain unchanged. The full fixture
module passes 10 tests; the complete package rerun using the exact CI seed
`712099` passes 25 law groups, 5 properties and 1,590 tests, zero failures
(`/tmp/aikido-sticky-ci-seed-tests.log`). Repeated quality passes
(`/tmp/aikido-sticky-fixture-quality.log`). All production/proof inputs are unchanged
by this test-only correction; the earlier coverage/docs/demo results still apply.
Failed initial CI: https://github.com/barnabasJ/aikido/actions/runs/48769097522 .

The replacement `3bc0c5d1` passed both full package suites, quality and docs, but
its demo run exposed an omitted synthetic credential target: `:fast` was configured
for weighted routing but absent from the demo resolver's authorized ID list. The
port-dependent selection could choose the backup and hide that defect. The resolver
now includes `:fast`; the real-socket test additionally pins and exercises each
configured weighted target, independently of the hash selection. The strengthened
case reproduced `:resolver_failed` / `:unauthorized` before the fix. All 182 demo
tests then pass with exact CI seed `452214` and the CI default eight cases
(`/tmp/aikido-sticky-demo-both-targets-{red,green}.log`); repeated quality passes
(`/tmp/aikido-sticky-demo-fix-quality.log`). Production library and proof code are
unchanged by this example-only correction. Failed replacement CI:
https://github.com/barnabasJ/aikido/actions/runs/48771331990 .

Required exact-head GitHub compatibility and all-nine-mutation proof CI are
separate immutable publication receipts. No pending remote check is claimed green
by these local results.

## Lynx upstream check

Read 2026-12-11 from GitHub's compare/commit/content APIs. This checkout pins the
exact upstream Git revision `40ca512f77070284248e88b3dbbaa26ee71f9535` (the dependency
reports version 0.2.0), rather than a floating main branch. Upstream main was
`035cfe84d5bdd35ef115420f2d1d12138efb25d2`, ten commits ahead, with the same
`leanprover/lean4:v4.36.0` toolchain. Changes include Except/Result coercion,
reverting the `withNext` optimization, binary/time-unit/sqrt models, warnings as
errors, and float-overflow model/proof corrections. The current proof pin was not
changed by this read-only check. Its native integer/affinity/map laws and all
mutation receipts continue to name their exact toolchain.

[Immutable upstream comparison](https://github.com/josevalim/lynx/compare/40ca512f77070284248e88b3dbbaa26ee71f9535...035cfe84d5bdd35ef115420f2d1d12138efb25d2).
