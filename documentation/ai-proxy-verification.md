# Aikido proxy implementation and verification

Date: 2026-12-11.

## Delivery status

**Local supplier release gates passed, including explicit OAuth account selection.**
The Makewright contract review proved that native `chatgpt_account_id` was rejected
by the original proxy allowlist. A synthetic regression reproduced
`:invalid_authentication`; corrected buffered/streaming socket tests now observe
the actual selected-account and bearer headers using an opaque synthetic token.
The SDK pin is unchanged.

The proxy supports immediately returned
native streams with safe same-handle retry/fallback for explicitly rejected
capacity before response activity. Prior provider activity, ambiguous acceptance
and committed output prevent replay. Final response assembly uses the successful
native provider/model/context. No buffered substitute or status observer is used.

The full tests/coverage and uncached production laws, quality, docs and demo were
rerun for this correction. Mutation evidence applies to the unchanged production
Routing/Failure bytes and all 25 unchanged Lean postludes, checked against the
released 158bd4c4 baseline; required remote CI independently repeats the mutation
workflow. SDK receipts apply to the unchanged exact dependency pin. The manifest
excludes only itself to avoid a self-reference. GitHub publication identity and
remote CI status are separate handoff receipts. Supplier gates do not establish
Makewright adoption or a deployed usage-window journey; the application owner
retains its recovery, integration and production verification gates.

The subsequent dependency-only security reconciliation and its native Ash input
validation qualification are recorded in
[dependency security verification](dependency-security-2026-12-11.md).

The independent weighted-sticky follow-up has its own
[verification record](weighted-sticky-routing-verification.md); it does not
automatically change the accepted Makewright integration baseline.

## Source and dependencies

Implementation: `codex/ai-proxy`, worktree
`/home/joba/sandbox/jido/tmp/worktrees/ai-proxy`, based on verified GitHub main
`025c89281d96ccd253cefa0a7a48be2c7e4d41ce`. A fresh remote read before final gates
still returned that revision. The original shared `codex/thread-follow` checkout
at `6adfbb35` and its unrelated work are preserved. No reset, stash, clean or
shared branch switch was used.

| Component | Exact selected version |
| --- | --- |
| Release QA | Elixir 1.19.5, OTP 28.5.0.4 |
| Development checks | Elixir 1.20.0 (compiled OTP 28), runtime OTP 29.0 |
| Lynx | `40ca512f77070284248e88b3dbbaa26ee71f9535` |
| Lean | `leanprover/lean4:v4.36.0` |
| ReqLLM root/demo | `78ee402f5e3d4c86fdd16f5d1d5ee6c29e7c0848` |
| ReqLLM upstream base | `56a74261042f20f1ce638ff6c92ecf35eec8d0bf` |
| Finch | 0.25.0 |

The fork retains upstream and existing fork ancestry without force pushing. Its
changes cover total deadline, transport retry budget, cancellation, transient
native stream-task tracing context and WebSocket owner cleanup. The redundant
status observer was removed. See `reqllm-upstream-tracking.md`; the December 28
upstream-review reminder already exists.

Makewright's owner reports main/bootstrap `61376734` serving and healthy, while
recovery remains active. Detailed source evidence was acquired from canonical
main `2fd8270d0545c406dea68bccf2b06d69d030cb03`; adoption requires an owner refresh. Earlier local `f140f2c2` source and
historical path-dependency observations are not current integration authority.
The current packet and user decisions are referenced in
`makewright-proxy-integration-handoff.md`. Exact supplier adoption and production
runtime provenance remain application-owned checks.

## Implemented contracts

Typed configuration goes directly in the existing model slot with `Proxy.Client`,
or through the standalone API. Production routing/classification functions use
explicit state, time, events and data effects. Actions adopt state; short
directives launch supervised units that report typed result signals. Restored
requests terminate without replaying effects.

One budget and original deadline cover preparation, waiting and native target
calls. The default budget is three reservations. Known rejected rate limits wait
and retry the current target for delays at most the configurable 5,000 ms
threshold; longer waits prefer a currently eligible ordered fallback. Without an
eligible alternative, the current target may wait within budget and deadline.
Absent usable Retry-After evidence, backoff defaults to 1,000 ms. Quota exhaustion
without a reset blocks its explicit capacity group for the request. There is no
semaphore, lock or cross-request coordination.

Reservations count native ReqLLM calls, not every wire submission. Native
WebSocket-to-HTTP size fallback can resubmit before observed output within one
reservation and deadline. Independent outer/HTTP/stream retries, redirects and
response caching are disabled. Missing dispatch/usage evidence remains unknown.

Native streams return immediately. Clearly rejected capacity with explicit absence
of prior response activity may retry or fall back on the same native handle.
Prior provider activity (even without a public chunk), ambiguous acceptance and
committed generation/tool output prevent replay. Final assembly selects the
actual successful native provider builder, model and context. Native causes and
Retry-After headers survive. Halt, close, deadline and owner death release local
resources; cancellation cannot undo work a provider already accepted.

Credential resolver modules and references are persistable data. Tokens, tools,
messages and diagnostic callbacks travel privately between caller and worker.
Authentication resolves freshly under current scope for each native target call.
Standalone inline authentication is transient only; agent paths reject it.
Proxy models bypass legacy whole-model preparation. Existing direct-provider
preparation failures now retain the original native cause through persistence. Existing native Req plugins
and streaming Finch hooks can be supplied transiently by the resolver for exact
request diagnostics. Applications own logging, redaction, retention and export.

Accepted messages preserve logical alias/revision, selected target/provider/model,
provider-reported model, request/attempt identity, first target, retry and actual
fallback flags. Same-target retry does not falsely report a model switch. Native
Ash scope/tracing propagates through signals, workers, waits and deferred streams;
this does not establish that an application has deployed an OTLP exporter.

## Formal scope and assumptions

There are 34 named DSL laws in 14 groups and 25 native Lean postlude modules.
They import freshly translated production functions; private helpers remain
private in Elixir. There is no shadow router, admitted proof, custom axiom or
production-only verification switch. Required CI pins tooling and fails on
missing tooling or failed proofs. Ordinary `mix test` includes the laws.

The general sequence theorem initializes through actual `Routing.initial/3` and
folds actual public `Routing.transition/4` over arbitrary finite supported
(event, integer-time) lists. It establishes defined results, typed state,
configured pending membership, original reservation/observed-or-unknown dispatch
accounting bounds, unchanged identity/deadline and monotonic commitment.
Compositional proofs cover native candidate construction/order/capability evidence,
selection, reservation, outcome acceptance, cooldown groups, rate-limit target
reinsertion, waiting, planning, commitment and finishing. Scalar laws establish
the inclusive short-wait preference and eligible-fallback choice.

The structural target/state/policy schemas have inhabited constructors; they do
not assume safe results. Budgets are nonnegative integers, deadlines/times are
arbitrary integers, policy thresholds/backoffs have integer presence, and target
and event lists have arbitrary lengths. These domains include validated inputs
and additional cases. The initializer establishes accounting/membership, and each
transition preserves them. See `test/aikido/ai/proxy/laws/README.md` for precise
assumptions and vacuity review.

Lynx translation/runtime semantics remain trusted boundaries. Proofs do not
establish network delivery, provider billing, database authorization or exactly-once
external effects. Three property groups and real socket/persistence tests cover
selection-oracle comparisons, reachable traces, malformed configuration, actual
dispatch counts, credentials, lifecycle and restore behavior. Mutation checks
require named law failures for wrong order, replenished budgets, forbidden replay
and post-commitment fallback; missing tooling does not count as detection.

## Cold-start fixture correction

Compatibility CI on OAuth revision 173511e4 found the short streaming retry test
could exhaust its 5,000ms whole-request budget before its intended one-second
retry. A fresh single-scheduler BEAM reproduced failure after the first rejection;
the unchanged assertions pass in 5.6 seconds with a 20,000ms fixture budget.
Only that test's total budget changes. The Retry-After value, production five-second
wait/fallback threshold, equal-original-deadline assertions and independent strict
expiry/cancellation tests are unchanged. Full coverage with the failing CI seed
677895 passes all 1,576 tests. Production source, rendered guides and SDK bytes
remain identical to 173511e4; its quality/docs/demo receipts therefore apply, and
final remote CI repeats all required gates. The 173511e4 required proof/mutation
workflow also completed successfully (run 48673536761).

## Commands and results

Release-baseline environment:

```sh
export ELAN_HOME=/tmp/aikido-elan
export PATH=/home/joba/.local/share/mise/installs/elixir/1.19.5-otp-28/bin:/home/joba/.local/share/mise/installs/erlang/28.5.0.4/bin:/tmp/aikido-elan/bin:$PATH
export MIX_BUILD_PATH=_build/qa-1.19
export MIX_ENV=test
export ERL_FLAGS='+S 4:4'
```

| Check | Result |
| --- | --- |
| OAuth focused `mix test test/aikido/ai/proxy/buffered_test.exs --max-cases 1` | 13 passed, including actual buffered/streaming selected-account headers. Before the correction, the new native-key regression failed with `:invalid_authentication`. |
| Release `python3 scripts/verify_proxy_proof_mutations.py` | All four unsafe mutations detected by their named laws for the identical Routing/Failure/Lean core; original hashes match released 158bd4c4. |
| Release `LYNX_CACHE=0 mix test --cover --max-cases 1 --seed 677895` | 14 law groups (34 named laws), 3 properties, 1,576 tests; zero failures, no exclusions; 88.4% coverage. |
| Release `MIX_ENV=dev mix quality` | Passed: format, compilation, Credo, Argus zero findings; Dialyzer zero errors, zero skips. |
| Release `MIX_ENV=dev mix docs --no-open --warnings-as-errors` | Passed. |
| Demo release `mix format --check-formatted` and `mix test --max-cases 1` | Formatting passed; 182 tests, zero failures. |
| SDK `REQ_LLM_FIXTURES_MODE=replay mix test` | 6,296 passed; 72 excluded by SDK offline defaults. |
| SDK `MIX_ENV=dev mix quality` and docs warnings-as-errors | Passed; Dialyzer zero errors, zero skips. |

The final full run includes native preparation-cause persistence and older
checkpoint error compatibility regressions. Intermediate checks found a transient
MapSet opaque-type mismatch; stream retirement now uses a plain key map, and the
refreshed quality gate passes without ignores. The adapter rejects inline
credentials in both direct and nested controls; standalone inline inputs remain
private and are absent from actual durable snapshots and typed routing signals. A separately sampled wall/monotonic millisecond
assertion also required its one-tick quantization bound; the exact original
absolute cutoff is still asserted at the native adapter, and the 12 focused
deadline/preparation tests pass. A further 13 focused diagnostic/compatibility
tests pass, including formatting old checkpointed errors without the newly added
cause field. No production timeout behavior was relaxed. No Lean warnings were
emitted. SDK tests use recorded/synthetic providers, not live billable calls.

Cold-budget evidence: `/tmp/aikido-proxy-stream-wait-cold-budget-{red,green,coverage}.log`.
Current correction logs: `/tmp/aikido-proxy-oauth-account-{red,modes,coverage,quality,docs,demo}.log`.
Unchanged-core mutation/general postlude receipts: `/tmp/aikido-proxy-stream-event-{mutations,postlude}.log`
and `/tmp/reqllm-stream-event-{full,quality,docs}.log`.

Mutation receipts: `tmp/proxy-proof-mutations/results.json` and per-mutation logs.
The source manifest `ai-proxy-source-sha256.txt` records the final changed source
files, excluding its own hash. GitHub publication identity is recorded separately
to avoid a self-referential commit/hash claim.

Quality runs in the standard development environment. An initial test-environment
quality invocation also analyzed test helpers and reported twelve informational
registered-process lookup findings; these were not hidden by adding ignores.
The production development-environment quality gate is recorded separately above.

Quality retains three narrow Argus acknowledgments: independently addressed
agent instances share `AgentServer.handle_call/3`; DurableServer owns hosted exit
trapping; interface atoms originate in trusted compile-time Spark DSL. Other
analyses and the strict zero-finding threshold remain enabled.

Fresh dependency compilation emitted existing upstream warnings from AshQuint,
TOML and SweetXml; OTP's Xmerl emitted missing-specification warnings while
building Dialyzer tables. Project compilation and the required quality/docs gates
passed. These dependency notices were not suppressed or treated as project
verification failures.
