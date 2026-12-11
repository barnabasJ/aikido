# Proxy production proofs

The ExUnit law files use the exact pinned Lynx dependency and `lean-toolchain`.
The `production transitions` group also verifies every Lean module in `lean/` as
Lynx postludes before verifying its DSL laws. These modules import Lynx's freshly
translated **production** `Routing`, `Failure`, `Config` and native dependencies.
They do not introduce a second routing implementation or production-only proof
switches. Private production helpers remain private in Elixir.

## General transition sequences

`AikidoProxyProof.Sequences.initialized_sequences_are_defined_and_bounded` starts
with the actual `Routing.initial/3` result and folds the actual public
`Routing.transition/4` over an arbitrary finite list of supported events and
integer times. The fold only decodes the native return tuple; it neither chooses
targets nor executes effects. The theorem establishes defined successful routing
results, a valid state schema, reservation/dispatch accounting bounded by the
original budget, the unchanged deadline and request identity.

`finite_sequences_preserve_accounting` also accepts any state satisfying the
proved invariant. It preserves configuration/request identity, deadline and
commitment, never increases unreserved budget and never decreases reservations.
Every prefix is another arbitrary finite list, so these preservation statements
apply throughout a trace. Accounting includes an outstanding reservation and
unknown invocation evidence; missing evidence is never treated as measured zero.

The compositional proof modules verify the actual candidate, reservation,
acceptance, planning, rate-limit retry/reinsertion, wait, commitment and finishing
functions. The request-local preference laws cover the inclusive five-second
threshold and eligible-fallback decision against the production predicate. Other laws cover
first eligible selection, configured membership, exact capability evidence,
capacity-group exclusion, replay classification, terminal absorption, stale and
duplicate outcomes, expiry and cancellation. The native-call budget includes a
ReqLLM transport switch within the same call; it does not bound wire submissions.

## Assumptions and inhabited inputs

- Target IDs are atoms, capability evidence is a proper list, enablement is a
  boolean, and cooldown entries contain integer cutoffs. Arbitrary target and
  remaining-ID list lengths are supported. Lookup/selection proofs also accept
  duplicates and empty lists, which are broader than validated configuration.
- `StateValues.describes` specifies the native field types and presence through
  map lookups. Unused native fields remain arbitrary. It is not a predicate that
  assumes the transition's result is safe.
- `accounted` and `belongs_to` are inductive invariants, not assumed conclusions:
  the actual initializer establishes them, and each actual transition preserves
  them. `belongs_to` requires a pending target to be configured; candidate
  construction and reservation establish that requirement before any outcome is
  accepted. This makes the accepted target lookup total.
- `RetryPolicy` requires the two native policy fields to contain integers; its
  `from_fields` constructor supplies inhabited examples for arbitrary extra fields.
  This is a type/presence assumption, not the desired retry conclusion. Thresholds
  and backoffs are arbitrary integers in the theorem, broader than validated
  nonnegative/positive production options.
- Budgets are nonnegative integers; validated configuration's positive bounded
  budget is a subset. Deadlines and event times are arbitrary integers, including
  backward time changes. No theorem reads a clock.
- Supported events are advance, cancel, commit, typed outcome, and an irrelevant
  event. Outcomes include matching and stale identities, any atom classification,
  optional integer cutoff, true/false/unknown invocation evidence, and optional
  native usage maps. Arbitrary request terms and unused map fields are allowed.
- Native map lookup and binding bridge lemmas preserve map semantics. Typed data
  encodings are proof witnesses/specifications, not independently executed
  routing decisions. Initial bindings are checked against the actual initializer.

Reachable ExUnit examples and generated production traces exercise initialization,
reservation, accepted/forbidden replay, commitment, duplicates and shared cooldowns.
There are no admitted proofs, custom axioms or disabled Lean proof checks.
Lynx's translation and runtime model are trusted boundaries; these proofs do not
establish network delivery, provider billing, database authorization or exactly-once
external effects. Real socket and persistence tests cover those runtime contracts
within their stated scope.

## Running and CI

```sh
MIX_ENV=test LYNX_CACHE=0 mix test test/aikido/ai/proxy/laws --max-cases 1
MIX_ENV=test python3 scripts/verify_proxy_proof_mutations.py
```

Lean and Lake must be installed with the repository's exact toolchain. Required
CI installs that toolchain and fails on missing tooling or proof failure; it does
not conditionally skip this job. Development caching is useful while editing, but
final verification and CI set `LYNX_CACHE=0`.

Run mutation checks only in an idle checkout. They temporarily change actual
production source, require a named proof failure, and restore the original bytes
in a `finally` block. Logs and original source hashes are written beneath
`tmp/proxy-proof-mutations/`.

The stream classification laws additionally prove that prior native response
activity prevents replay, explicit absence of activity preserves classification,
and only the five recognized protocol capacity codes permit replay. These laws
use arbitrary native terms for classification and code inputs. The socket tests
connect those pure classifications to native HTTP/WebSocket terminal facts,
including accepted wire events that produce no public chunk.


## Weighted sticky selection

The weighted law group translates actual production `Weighted.choose/2` and
loads `weighted_lean/AikidoProxyWeightedProof.lean` as a required postlude. Its
finite-pool theorem proves defined results and positive configured membership
for arbitrary finite pool length, nonnegative integer weights and nonnegative
tickets. Every in-range ticket selects a positive configured member; zero
weights cannot win. Separate interval laws prove head selection,
recursive ticket consumption and exhaustion. The recursive DSL law assumes an
observed tail result; the unbounded postlude establishes definedness independently,
so that premise does not assume the overall selector is correct. Executable
witnesses cover zero weights, first/last interval positions and exhaustion.

The existing routing/transition laws still cover budgets, cooldowns, commitment,
deadlines, replay and configured membership for the resulting request-local
order. The hash-to-ticket adapter is deterministic, with generated distribution
checks; these proofs do not establish SHA-256 uniformity or exact finite-session
ratios. Production affinity lifecycle proofs are described below; authorization
integration also has generated/real socket and durable-restore regressions. The mutation script additionally changes
the weighted interval boundary and requires a named production-law failure.


## Sticky-session lifecycle

`affinity_test.exs` checks actual production retention and binding adoption and the
pure checkpoint core used by native Slice callbacks. Required Lean postludes prove
unbounded eligible-list first match/membership, arbitrary-map adoption, and defined
checkpoint/ordinary/fresh restore with affinity preservation. A round-trip theorem
composes actual projection and restore. The composed fallback law ties binding
adoption to later configured-target retention, including a zero-weight standby.
Executable native witnesses inhabit primary/fallback, populated-history and
interrupted-state assumptions. Four additional production mutations must fail
named retention, key-invalidation, adoption and restore laws.

Response/JSON casting, hash construction and durable I/O are integration boundaries;
the restore core quantifies over arbitrary prepared contexts and estimates. See
`documentation/sticky-session-proofs-verification.md` for the exact scope. None of
these laws uses a shadow affinity implementation or an assumed expected result.
