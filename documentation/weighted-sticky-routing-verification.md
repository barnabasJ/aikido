# Weighted sticky routing verification

Date: 2026-12-11. The user authorized this independent follow-up while Makewright
integration waits. The accepted consumer baseline remains Aikido `4b652d9b` and
ReqLLM `78ee402f`; this change does not adopt a new consumer pin or route policy.

## Production behavior

- `Policy.routing` defaults to `:ordered`; `:weighted_sticky` is opt-in.
- `Target.weight` is a nonnegative integer (default 1). Weights allocate initial
  sessions, not individual turns. Zero excludes initial assignment but permits a
  prior eligible affinity and ordered safe fallback. All-zero pools cannot assign
  a new session.
- A deterministic SHA-256 digest binds the session to its configuration revision
  and route identities. The digest maps to a ticket in eligible targets' weighted
  intervals. Weight changes alone do not evict affinity while the other route data
  and revision remain stable. Revision/model/account-reference/endpoint changes
  invalidate it; current capability evidence is checked every call.
- Standalone callers supply `session_key` and persist/pass
  `Affinity.from_response(response)`. `Policy.session_key` can bind an application
  thread across runtime identities. Native agents otherwise use their agent ID.
  The typed `ai.proxy_affinity` startup field seeds externally persisted affinity
  when an application creates a replacement agent identity.
- Native model-result actions adopt the successful affinity into a dedicated
  slice attribute. All normal/tool/handoff/resume descriptors carry it. Context
  replacement and checkpoint/restore retain it independently of model history.
- Authentication is resolved freshly under current scope for every native call.
  Authentication failures stop; authority/revision changes belong to the app.
  No token, callback or socket is affinity. No cross-request coordinator is added.
- The selected target runs first; remaining targets keep configured fallback
  order. The existing original deadline, reservation budget, five-second wait
  preference, capacity groups, stream commitment and cancellation rules apply.

The allocation hash is not a formal uniformity guarantee for application session
keys. Generated tests check a 1:3 sample across 10,000 independent session keys;
the ticket selector has exact relative interval sizes. Applications apply returned
bindings in conversation order; concurrent callers have no shared binding store.

## Proof and test evidence

The existing production routing/transition proofs remain required. Adding the
weight field changed a generated target-list literal name used by one proof;
its witness is updated, without changing production routing or adding axioms.

The new required weighted groups translate production `Weighted.choose/2`.
Their `weighted_lean/AikidoProxyWeightedProof.lean` postlude proves definedness
and positive configured membership for arbitrary finite pool length, nonnegative
integer weights and nonnegative tickets. A second unbounded theorem proves every
in-range ticket selects a positive member. Interval laws prove head selection,
recursive ticket consumption and exhaustion. Executable cases inhabit the zero,
first/last ticket and exhausted assumptions. The recursive DSL law takes an
observed tail result as a premise; unbounded definedness is proved independently.
These proofs do not model SHA-256 as uniform or claim exact finite-session ratios.

Generated properties check exact ticket counts, stable preference membership and
fallback order. Unit cases check deterministic assignment, zero-weight drainage,
revision/model/credential-reference invalidation, capability/enablement changes,
JSON affinity round trips and malformed configuration rejection before dispatch.

Real local socket regressions run both buffered and native streaming agents:
429 on the weighted primary, success on fallback, context replacement, stop/
restore, credential rotation and a second successful request on the retained
fallback. A JSON-round-tripped binding also seeds a replacement agent identity
through the public startup configuration and directly selects that fallback.
They assert actual request models and bearer headers and no restored request
replay. All providers/credentials are synthetic.

The demo adds two healthy weighted targets (1:3) and two native calls with one
session binding; its existing single/ordered examples remain available.

## Release gates

- Focused production weighted groups and unbounded postlude: passed.
- Focused existing transition proof plus weighted unit properties: passed.
- Native agent/stream runtime regressions: passed.
- Full quality: passed (Credo/Argus no findings; Dialyzer zero errors/skips).
- Documentation with warnings-as-errors: passed.
- Full demo suite: 182 tests, zero failures, including weighted UI/local calls.
- Final full suite/coverage: 16 law groups, 5 properties, 1,588 tests, zero
  failures; 88.5% coverage (`/tmp/aikido-weighted-final-cover.log`).
- Five required proof mutations: all detected with named failures; every original
  source byte restored (`/tmp/aikido-weighted-mutations.log` and
  `tmp/proxy-proof-mutations/results.json`). Their three production core files and
  interval laws are unchanged by the final tagged-affinity edge-case fix; the
  required exact-head CI repeats all five checks.
- Final identity regression: valid atom `false` initially reproduced no-target;
  canonical tagged preference results now retain it correctly. Its red/green
  focused checks and final full suite pass without narrowing target ID types.
  Logs: `/tmp/aikido-weighted-atom-{red,green}.log`.

Full-suite commands use Elixir 1.19.5 / OTP 28.5.0.4, pinned Lean 4.36.0,
`ELAN_HOME=/tmp/aikido-elan`, `ERL_FLAGS='+S 4:4'`,
`MIX_ENV=test MIX_BUILD_PATH=_build/qa-security-test LYNX_CACHE=0`.
Development quality/docs use the separate `_build/qa-1.19` directory.
Final commands and logs:

```text
mix test --cover --max-cases 1 --seed 677895
  /tmp/aikido-weighted-final-cover.log (exit 0)
mix q
  /tmp/aikido-weighted-final-quality.log (exit 0)
mix docs --warnings-as-errors
  /tmp/aikido-weighted-final-docs.log (exit 0)
cd examples/agent_app && MIX_ENV=test mix test --max-cases 1
  /tmp/aikido-weighted-final-demo.log (exit 0)
MIX_ENV=test python3 scripts/verify_proxy_proof_mutations.py
  /tmp/aikido-weighted-mutations.log (exit 0; five detected)
```

The mutation script must run only after other checkout builds finish and must
restore every original source byte. Its weighted boundary mutation must produce
a named production-law failure; missing tooling is not a detection.

GitHub publication and exact-head CI are separate receipts. No Makewright source,
model/provider configuration, serving state or deployment was changed here.


The subsequent lifecycle-proof extension is documented in
[Sticky-session production proofs](sticky-session-proofs-verification.md), including
production retention, binding adoption and arbitrary-state checkpoint/restore.
