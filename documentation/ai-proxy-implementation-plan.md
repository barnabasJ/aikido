# Aikido.AI.Proxy implementation plan

## Objective and agreed scope

Implement a reusable model routing layer in `Aikido.AI.Proxy`, supplied directly
with configuration. Support one target or explicit ordered fallback across
provider/model targets. Integrate with Aikido agents while preserving native
ReqLLM conversations, responses, tools and streams. Ordinary Elixir callers must
also be able to use the proxy without creating a conversational agent.

Credential references identify a resolver module and persistable application
data. Resolve authentication immediately before each physical provider attempt.
Keep resolved authentication transient. Restored agents retain references and
resolve current credentials for their next authorized run.

Build the routing implementation around pure transitions and verify the actual
production functions with Lynx. Formal verification, property tests and runtime
integration tests are required parts of delivery.

Makewright owns its organization records, UI, authorization, encrypted credential
store, OAuth refresh coordination, accounting and `.forge` references. Aikido
defines reusable contracts and executes the supplied policy. Do not implement
Makewright changes or HTTP hosting in this work.

## Verified implementation baseline (2026-12-10)

The initial checkout was stale: `codex/thread-follow` at `6adfbb35` was 61
commits behind freshly fetched GitHub `main`. At the user's explicit request
to check the current shared baseline, implementation moved to the isolated
`codex/ai-proxy` worktree at `tmp/worktrees/ai-proxy`, based on `025c8928`.
The original branch and unrelated modifications were preserved. Only this task's
new proxy work was moved; its changes to previously clean Mix/formatter files
were removed from the original checkout after copying.

This base includes the previously inspected Makewright Aikido pin `0bc08b29`,
the Precision checkout's committed pin `b96a8f9b`, and its actual Aikido checkout
`4ff6cbd4`. Precision's Aikido checkout also has unrelated uncommitted changes;
those are not claimed to be included. Its recorded embedded remote-main ref
`c93241c090` still pins `0bc08b29`. A fresh embedded ref query was blocked by
Git authentication (broken credential helper and unauthenticated access refusal),
so the recorded remote-tracking ref is not represented as a fresh live read.
No Makewright files or production processes were changed.

Current main already provides `ModelRequest`, `ModelRequestBudget`, receiver
preparation, stream receipts and absolute deadline forwarding. Use these native
contracts and the existing exact ReqLLM fork pin `c202c20c`, rather than the
older baseline's Hex ReqLLM. Lynx is pinned to `40ca512f77070284248e88b3dbbaa26ee71f9535`
with its declared Lean `leanprover/lean4:v4.36.0` toolchain.

## Repository baseline and implementation discipline

The planning checkout has HEAD `6adfbb35` and substantial unrelated uncommitted
work. Read the current `AGENTS.md` and `test/AGENTS.md`, inventory changes before
editing, and preserve that work. Do not reset, stash, switch the shared checkout,
or stage unrelated paths. Reinspect files before modifying overlapping changes.

The Aikido version inspected in Makewright's earlier investigation was
`0bc08b2922b7632dd719cb95a8452c68a6315f8b`, with ReqLLM fork
`c202c20c8eafc2a438969d4295d0b0ba2543c125`. The initial planning checkout lacked
the inspected `ModelRequest` and `ModelRequestBudget` contracts; the verified
implementation base includes them. Implement against the actual working tree
and verify installed dependencies. Do not assume downstream APIs or replace
dependency pins incidentally.

Keep the canonical action/directive separation from AGENTS.md. Reducers return
sparse changes and descriptors. Directives return `:ok | {:stop, reason}` and
never mutate domain, runtime or process state. Break request workflows into
actions, effects and result signals; never implement a blocking fallback loop
inside a directive callback.

## Public configuration and API

Use the existing model-client seam as the agent-facing entry point. The proposed
configuration uses `client: Aikido.AI.Proxy.Client` and a typed proxy configuration
in the existing `model` slot. Do not introduce a competing `proxy` attribute.
Support map input through native Ash casting to the same contract.

```elixir
client: Aikido.AI.Proxy.Client,
model: %Aikido.AI.Proxy.Config{
  targets: [
    %Aikido.AI.Proxy.Target{
      id: :primary,
      model: "openai:...",
      credentials: %Aikido.AI.Proxy.CredentialReference{
        resolver: MyApp.LlmCredentials,
        reference: %{id: "credential-id"}
      }
    }
  ],
  policy: %Aikido.AI.Proxy.Policy{
    max_attempts: 2,
    fallback: :safe_only
  }
}
```

The example defines the intended API shape; field details must be frozen with
the first contract tests. Targets have unique stable IDs, physical model inputs,
provider generation/transport options, credential descriptors, enabled status,
capability requirements/evidence and optional capacity-group identifiers.
Configuration may carry an application revision/identity, but does not require
a database-backed alias catalog. Freeze the effective configuration for each
logical model request; do not hot-swap targets during fallback.

Define these feature-owned modules beneath `lib/aikido/ai/proxy/`:

| Module | Responsibility |
| --- | --- |
| `Config`, `Target`, `Policy` | Typed supplied configuration and native validation |
| `CredentialReference`, `CredentialResolver` | Persistable references and resolver behaviour |
| `RequestState`, `Outcome` | Secret-free request decisions and normalized observations |
| `Routing` | Pure selection and state transitions |
| `Failure` | Pure replay classification over normalized provider evidence |
| `Attempt` | One supervised credential preparation and provider attempt |
| `Client` | Existing ReAct client compatibility |
| `RequestAgent`, feature actions, signals and directives | Request lifecycle through the native pipeline |
| Feature-owned types and errors | Enums, contracts and structured public failures |

Names may be refined to match cohesive responsibilities. Avoid generic
implementation modules or business-action redispatch by signal type.

Expose `Aikido.AI.Proxy.generate_text/3` and `stream_text/3`, returning native
ReqLLM response and stream shapes. Execution controls such as scope, deadline,
cancellation and correlation are explicit runtime input, separate from persisted
configuration. Proxy-only options must not leak into provider options. Keep
existing custom clients working and use native Ash scope/tracing propagation.

The first delivery covers buffered text, streaming text and model-generated tool
calls. The proxy never executes tools. Preserve supported structured content and
provider options; reject unsupported operations or incompatible target choices
explicitly. Do not silently flatten histories or discard provider metadata.

## Credential lifecycle and checkpoint contract

Define a module-based resolver callback accepting the reference, current native
scope and execution controls, and returning transient authentication or a tagged
structured error. Resolver configuration must be data, not a closure, PID,
reference or runtime handle. The reference itself must not contain secrets.

The host resolver owns loading credentials, proactive refresh, encryption,
refresh serialization and revocation. Aikido invokes it for the selected target
before every attempt, including later turns and handoff requests. Aikido must
recheck cancellation and remaining time after resolution and before dispatch.
Treat resolver failure separately from provider failure. Do not blindly refresh
and replay every authentication error.

Resolve and use authentication inside the supervised attempt worker. Never send
resolved authentication back to reducers or place it in state, descriptors,
signals, telemetry, public errors or response metadata. Resolve only the chosen
target; do not eagerly load every target's credentials. Respect the remaining
deadline throughout resolution and refresh.

Standalone direct calls may accept inline credentials as transient input. Agent
configuration and durable defaults require credential references. Reject inline
authentication and anonymous resolver functions at those persisted boundaries.
Also reject authentication hidden in target model maps, URLs, headers or options;
marking an attribute sensitive is not sufficient. Avoid broad changes to legacy
direct-provider configuration as part of this feature.

Persist configuration, resolver module identity and reference data. Do not persist
resolved tokens, refresh tokens, caller scopes, prepared callbacks or stream
handles. Restored agents require a new authorized invocation; do not restore an
actor from arbitrary reference data or infer authority from a credential ID.
Missing resolver code, removed credentials and revoked scope produce explicit
errors. Preserve the existing interrupted-run policy; never replay in-flight
external work on restoration.

## Pure routing and transition model

Use an ordinary pure function with a contract equivalent to:

```elixir
transition(config, request_state, event, now)
# => {:ok, next_request_state, effect_descriptions} | {:error, structured_error}
```

`RequestState` contains the pinned configuration identity, logical request ID,
attempt identities, budget, original absolute deadline, selected/remaining
targets, observed cooldowns, cancellation, commitment and terminal status. It
contains no authentication, callbacks or network handles. Supply time and
observations explicitly; do not read clocks, process state, environment or
storage in routing functions. Generate IDs and timestamps at I/O boundaries.

Keep selection, eligibility, budget arithmetic, replay decisions, deadline/wait
calculations, outcome acceptance, cooldown merging and commitment transitions
pure. Normalize external SDK errors at the boundary, then classify explicit
status, provider codes, acceptance uncertainty and reset evidence with pure
functions. Unknown evidence remains uncertain.

Effects describe a selected attempt, bounded wait or terminal result. The request
resource's native actions adopt sparse state changes before effects execute.
Every accepted result must match request and attempt identity. Duplicate and
stale results cannot create work or count usage twice.

Reserve an attempt budget unit before launching an attempt. A failed resolver
may conservatively consume that reservation; record that no provider dispatch
occurred. Track actual dispatch separately. Each reservation permits at most one
physical dispatch. Never refund budget in a way that permits unbounded resolver
failures, retries or fallback. Specify this distinction in laws and telemetry.

Initial policy is ordered, safe-only fallback. Authentication and invalid-request
failures stop; uncertain acceptance, ambiguous timeouts and unclassified server
failures stop unless a future explicit policy supports them. Parse Retry-After
and quota/reset evidence without treating all 429s as independent capacity.
An active cooldown excludes all targets in its explicitly supplied capacity
group. Cooldowns are request-local in the first delivery; shared durable health
and proactive quota polling are deferred and must not be implied by the API.

## Runtime execution and native streams

Use an internal request resource to host the pure transitions and short effects.
Start it through a native domain action using DurableServer with temporary
retention and no automatic replay of interrupted requests. Ordinary proxy callers
need no conversational agent, but use the same Aikido runtime and request
pipeline as agent callers. Do not add a parallel instance manager or storage
adapter. Keep the pure core independent of the hosting resource.

One supervised attempt worker prepares the selected credential and performs one
provider request. It returns a normalized routing outcome. This is one attempt, not a
multi-target workflow; retries and the next target require another action and
effect. Capacity waits and scheduled backoff also return through the signal
pipeline. Directives do not call an AgentServer synchronously or wait for replies.

The proxy owns the physical-attempt policy. For proxy calls, bypass independent
outer model retries and disable hidden transport retries initially. Reject
conflicting retry configuration with an actionable diagnostic. Aikido still
supervises cancellation and the enclosing run deadline. Derive a request cutoff
once from the configured timeout and inherited deadline, and pass the same cutoff
through preparation, waits, transport establishment and stream consumption.
Verify actual SDK support and observed network counts rather than assuming a
timeout on the caller terminates upstream work.

Preserve `ReqLLM.Response` and `ReqLLM.StreamResponse` compatibility. Resolve
stream creation, producer ownership, lazy consumption, close semantics and
final metadata in an early vertical slice. Maintain bounded buffering and
backpressure. Closing, cancellation, owner death and consumer halt must release
capacity, producer tasks, sockets and subscriptions.

Commit before exposing the first generation chunk, including tool-call fragments
and other provider generation content. Empty heartbeats do not commit. Commitment
is monotonic; it cannot be cleared by a failed UI broadcast. After commitment,
stream failure terminates with partial-output status and never silently switches
targets. Allow fallback for clearly rejected capacity before response activity,
including errors discovered after the native handle returns. Runtime tests
must connect the decision core's commitment flag to actual chunk delivery.

Preserve tools and tool IDs. Only complete accepted tool calls reach the existing
ReAct tool pipeline. Model fallback never repeats completed tool effects. Check
context limits, history compatibility, structured output requirements, modalities
and provider-specific options before selecting a fallback target. Cross-provider
history conversion must be supported or explicitly rejected, not improvised.

## Agent integration and affected source

Keep the direct-provider and existing custom-client path working. Add native
validation for proxy configuration without performing I/O inside reducers or
Spark verifiers. Validate available resolver callbacks with appropriate compile
order handling and normal runtime module casting.

| Existing source | Planned change |
| --- | --- |
| `lib/aikido/ai.ex` | Document/types for proxy model configuration and runtime controls |
| `lib/aikido/ai/extension.ex` | Configuration documentation and defaults contract |
| `lib/aikido/ai/extension/transformers/build.ex` | Preserve typed configuration through generated attributes |
| `lib/aikido/ai/extension/verifiers/validate.ex` | Compile-time validation where sufficient information exists |
| `lib/aikido/ai_react/client.ex` | Document compatible proxy client and explicit execution controls |
| `lib/aikido/ai_react/signals/ask.ex` | Validate the supported request configuration at the native boundary |
| `lib/aikido/ai_react/run_state.ex` | Pure configuration selection, preserving proxy descriptors |
| `lib/aikido/ai_react/directives/llm_call.ex` | Pass current scope/deadline/correlation and supervise the proxy call |
| `lib/aikido/ai_react/cancellable_task.ex` | Coordinate cancellation without restarting a whole proxy request |
| `lib/aikido/ai_react/model_stream.ex` | Preserve native stream lifecycle and commitment propagation |
| `lib/aikido/ai_react/provider_pressure.ex` | Include effective target identity or invalidate observations across target changes |
| `lib/aikido/ai_react/slice.ex` | Reference-only persistence and interrupted-request restoration |
| Model-turn and handoff actions | Use the same validated descriptor and budget path |

Audit all model-call constructors: initial tools-ready, normal turns, turns after
tools, context handoff, handoff regeneration and resumed runs. Host authorization
must remain a separate native boundary. Internal signal scope and tracers travel
on envelopes; no serialized resolver reference grants authorization.

Attempt events include request/attempt identity, target ID, configuration identity,
ordinal, timing, outcome, replay decision, commitment, cooldown and usage
completeness. Keep observed usage distinct from estimated prices. Missing usage
after cancellation or failure is unknown, not measured zero. Provide typed native
events and existing tracing integration, without a second telemetry framework.

## Lynx proof plan

Use [Lynx](https://github.com/josevalim/lynx) by José Valim. The reference example
is [Crux PR 56](https://github.com/ash-project/crux/pull/56). The earlier inspection
used Crux head `7f60998dd75ace7e9fde8f11ed63e968c89debe6`, Lynx
`aa3e690f71735f9c6dfa99f264661055e0c7f955` and Lean
`leanprover/lean4:v4.36.0`. These are reference pins, not automatic dependency
choices. Inspect current instructions and select a compatible exact Lynx/Lean
toolchain pair. Do not assume the existing Crux dependency supplies Lynx.

Add a test-only Lynx dependency, `lean-toolchain`, required formatter rules and
an explicit CI proof job. Keep proof tests under `test/aikido/ai/proxy/laws/`.
Read installed Lynx instructions and use its actual API; syntax has evolved.
Run laws against the production routing/transition/classification functions and
their real dependencies. Do not prove a separately maintained shadow router.

| Law | Required statement over the validated domain |
| --- | --- |
| Configured membership | Every attempt names a target in the pinned configuration; outcomes cannot introduce another provider or credential reference |
| Eligibility | Selection excludes disabled, incompatible and actively cooled targets |
| Ordered selection | Selection returns the first eligible remaining target or an explicit no-target result |
| Budget conservation | Reservation decreases available budget once; other transitions never increase it; dispatches are bounded by reservations and the original budget |
| Terminal safety | Cancelled, expired, exhausted or terminal requests cannot reserve or dispatch another attempt |
| Commitment safety | Commitment is monotonic and prohibits fallback dispatch |
| Replay safety | Forbidden and uncertain outcomes cannot advance under safe-only policy |
| Deadline preservation | Transitions never extend the original deadline; waits are nonnegative and bounded by remaining time |
| Cooldown groups | An applicable observed block excludes every target in that capacity group; stale observations cannot shorten a stronger block |
| Outcome identity | Duplicate or stale outcomes do not consume budget, dispatch or contribute usage again |
| Defined results | Supported validated inputs produce a defined result, without exceptions or nontermination |
| Secret separation | Routing state and effect descriptions carry references, not resolver output; establish structural boundaries with tests as well as suitable laws |

Start with membership, ordering, budget, terminal and commitment laws. Extend
to transition-sequence invariants, classification, cooldowns and idempotence as
the production state contract stabilizes. Prove preservation from valid initial
states, not only isolated assertions about hand-picked states.

Review assumptions as carefully as conclusions. Provide inhabited input examples
and reachable branches. Use targeted mutations to demonstrate that laws detect
wrong ordering, budget replenishment, forbidden replay and post-commitment
fallback. Do not assume the desired property in a precondition. Do not use proof
holes or untrusted axioms. Record unsupported translated operations and refactor
cohesive pure mechanics where appropriate, without replacing production logic
with a proof-only substitute.

CI must fail on proof failure or missing required proof tooling. Ordinary ExUnit
tests may remain independently runnable; their success does not imply that the
proof job ran. Record the verified source revision, exact tools, law set and
explicit assumptions. Lynx proves selected properties under its translation and
runtime model; it does not prove upstream availability, authorization database
behaviour or exactly-once external effects.

## Property tests and integration acceptance

Generate valid and invalid configurations and event sequences against the same
production core. Include time advancement, cancellation, duplicates, stale
attempt outcomes, quota observations and commitment. Use an independent small
oracle for ordered selection where useful; do not merely restate each function.

Runtime acceptance must include:

1. Single-target buffered and streaming calls retain native response contracts.
2. Safe 429 on target A advances to B, with one observed dispatch per reservation.
3. Auth failures, invalid requests and uncertain timeouts stop under safe-only policy.
4. Budget exhaustion and original deadline prevent extra dispatch through outer or transport retries.
5. Resolver runs for each selected attempt and later model turn; rotated tokens are observed.
6. Cancellation during resolution, wait, establishment and stream consumption terminates owned work.
7. First exposed generation content commits; later failure never exposes replacement output.
8. Empty heartbeat, fragmented tool arguments, early close, consumer halt and owner death clean up correctly.
9. Target-specific options, native metadata, tool IDs and compatible histories survive; incompatible targets are rejected.
10. Completed tools are not executed again by model fallback.
11. Duplicate/out-of-order results cannot dispatch twice or double-count usage.
12. Checkpoint/restore contains only references and non-secret configuration; a new authorized run resolves a changed token.
13. Inline credentials, nested authentication and closure resolvers are rejected at persisted boundaries.
14. Resolver failure, missing resolver module, revocation and removed credentials produce structured errors retaining original transient causes.
15. Direct providers, custom clients, generated AI commands and all handoff paths retain their existing behaviour.

Use local HTTP/WebSocket fixtures to count actual requests and observe cleanup.
SDK mocks alone cannot prove transport retry counts or socket ownership. Use
`AikidoTest.Case`, `AikidoTest.AgentWait` and `AikidoTest.LifecycleWait`; subscribe
before triggering work and avoid test sleeps or completion polling. Use
synthetic credentials and providers; no live provider calls or secret reads are
needed. Host-specific OAuth concurrency and encrypted database persistence belong
to Makewright's later adapter tests; exercise their generic resolver contract here.

## Delivery milestones

### Milestone 1 Contracts and proof foundation

Inventory the actual baseline and dependency APIs. Add typed configuration,
resolver behaviour, request/outcome contracts and initial pure transitions. Set
up the pinned Lynx/Lean pair immediately. Deliver passing initial production laws
and property tests before broad runtime implementation.

### Milestone 2 Buffered vertical slice

Implement native request hosting, one supervised attempt and the callable API.
Prove single-target and safe A-to-B fallback with synthetic targets. Verify
per-attempt resolution, shared budget/deadline, actual socket counts and normalized
attempt events. Resolve any incompatibility with installed ReqLLM at this stage.

### Milestone 3 Streaming and cancellation

Implement native stream creation/consumption/closure with bounded buffering,
commitment and final response metadata. Verify early cancellation, partial errors,
owner death and cleanup. Extend commitment, terminal and outcome-identity laws.

### Milestone 4 Agent integration and restoration

Connect the existing client seam to explicit runtime controls. Cover initial,
ordinary, tool and handoff calls. Remove nested retries for proxy requests.
Verify durable configuration, reference validation, fresh auth after restoration
and existing direct-client behaviour. Use the same request implementation for
ordinary callers and agents.

### Milestone 5 Documentation and release checks

Add a guide and examples for one target, ordered fallback, module-based OAuth
resolution, static credentials in direct calls and durable restoration. Update
`README.md`, `usage-rules.md`, `guides/runtime-patterns.md`, `CHANGELOG.md` and
the relevant example app source/test/documentation. Explain replay and stream
commitment, usage completeness and the scope of proofs.

Run focused tests and proof groups during development. Final validation is
`mix test`, `mix test --cover`, `mix quality`, `mix docs`, affected example tests
and the required Lynx job on the supported Elixir/OTP baseline. Record commands,
results and genuine environment blockers. Do not claim completion with skipped
proofs, failing required checks or untested stream/persistence boundaries.

## Deferred capabilities and HTTP boundary

Defer weighted/latency/cost routing, proactive quota polling, shared durable
cooldowns, billing, credential storage, organization alias authoring, embeddings,
additional generation operations and an HTTP server. Do not introduce a
dependency on `llm_proxy` or a web server for this delivery.

A future HTTP adapter authenticates callers, obtains authorized configuration,
maps protocol input to the same callable proxy API, serializes responses and
cancels on disconnect. The core must not depend on Plug/Phoenix connections,
Makewright schemas or an OpenAI wire format. HTTP compatibility may expose a
subset of native ReqLLM features; it must not force lossy native contracts now.

## Follow-up routing algorithms after the first integration handoff

The user subsequently authorized implementing weighted sticky sessions independently
while Makewright integration waits. The accepted consumer baseline stays frozen at
`4b652d9b` plus ReqLLM `78ee402f`; this work does not change consumer adoption.
Weighted stickiness is the active supplier follow-up. Round-robin and automatic
cost/latency policies remain deferred.

The user requested weighted routing, round-robin and automatic cost/latency-based
selection as follow-up work, explicitly after handing the first version's current
single-target/ordered-safe-fallback algorithm to integration. Do not expand the
first delivery to include these algorithms. Preserve the current fallback,
commitment, deadline, credential-reference and producing-model metadata contracts
when designing them. Weighted random selection uses relative eligible-target
shares; weighted round-robin uses a deterministic distribution and needs an
explicit owner for scheduling state. Supply any randomness at an I/O boundary;
pure routing decisions must continue to consume explicit inputs.

### Session stickiness and cache preservation

Weighted routing must be session/thread-sticky, rather than choosing a new model
for every turn. Use weights when initially assigning an eligible target, then
retain that target across subsequent model calls, tool turns and resumptions.
Weights describe the distribution of new session assignments; they do not require
redistributing each session's individual requests to match a per-request ratio.

Affinity includes the selected target/provider/model and applicable credential
account reference. Preserve provider prompt-cache locality and native WebSocket
session reuse where supported. Do not promise cache sharing across models,
providers or accounts. Keep the existing producing-model provenance on every
accepted message so that any actual switch remains visible in persisted history.

Switch affinity only for an explicit application rebalance/configuration migration
or a permitted fallback condition. After a successful fallback, retain the new
target for subsequent turns instead of automatically bouncing back to the original
primary. Define how affinity is invalidated when its pinned configuration revision
changes or its target becomes disabled, incompatible or unauthorized. Temporary
capacity limits may warrant waiting rather than discarding cache locality; make
that an explicit policy choice within the original request deadline.

Persist only affinity identifiers and configuration identity. Keep authentication
resolution fresh per native target call; never persist tokens, callbacks or live
WebSocket process handles as affinity. Native connection lifetime remains an I/O
concern. Add tests for stable assignment across tool turns and checkpoint/restore,
controlled rebinding after fallback, configuration/authorization invalidation, and
weighted distribution across independent new sessions.

This is follow-up scope after the first current-algorithm integration handoff;
it must not delay or expand that first release.

## Completion criteria

The feature is complete when the typed direct configuration works for ordinary
callers and agents; references survive checkpoint/restore without credentials;
ordered safe fallback respects one physical budget and original deadline;
stream commitment and cancellation are verified against actual runtime effects;
the specified production laws pass with the pinned tools; property/integration
tests and repository quality gates pass; and user-facing documentation explains
the supported scope. Makewright and HTTP implementations remain separate work.


## Native transport refinement (2026-12-10)

The user explicitly chose to preserve ReqLLM WebSocket support and not charge
native transport switches as separate proxy attempts. `Policy.max_attempts`
therefore bounds reserved native target calls, including failed preparation,
rather than every underlying HTTP request or WebSocket submission. Native
WebSocket-to-HTTP size fallback remains within the same target call and original
deadline; independent HTTP/stream retries remain disabled. No HTTP-only transport
constraint is imposed. References to physical-attempt counting in the original
plan above are superseded by this distinction. Runtime tests count both actual
submissions and verify one reservation/provenance attempt through native fallback.

## Implementation review status (2026-12-10)

The local implementation, demo, producing-model provenance and native Ash tracing
are in `codex/ai-proxy` on verified Aikido main `025c8928`. The original shared
checkout and its unrelated work are preserved. See the verification record for
exact commands, source hashes and remaining proof scope.

The ReqLLM fork now includes official upstream main `56a74261`, preserving the
previous fork history. With the user's authorization, its deadline fixes
were ported to upstream's native runtime and a generic streaming task-start hook
was added. Published fork main is `78ee402f5e3d4c86fdd16f5d1d5ee6c29e7c0848`.
Aikido and the demo pin it exactly and use native Ash context transfer through
that hook. No replacement transport or parallel tracing protocol was introduced.
The SDK passes 6,296 offline tests, its quality gate and docs warnings-as-errors.
The native WebSocket session now closes its owned client when its owner exits,
verified by a real TLS regression. The redundant HTTP status callback was removed from the fork and Aikido; the demo
uses existing ReqLLM request telemetry. A December 28 reminder is set to review
remaining fork changes for upstreaming.

Transient native input and responses pass privately between caller and worker.
Routing state and effect descriptions retain references and normalized decisions,
not prepared callbacks or resolved authentication. Target options override common
generation options; endpoints are target-only; a transient Req response hook
retains normalized retry-reset evidence; interrupted reservations keep an unknown
dispatch count rather than inventing zero.

The user clarified that redaction, telemetry retention and export are application
policy. Native events invoke in-process handlers; handler visibility alone is not
external export. Aikido preserves original native causes and respects application
telemetry options. Existing-code changes and explicit signal/history/checkpoint
contracts are documented in the diagnostic policy audit and `AGENTS.md`.
Makewright configuration and production remain unchanged.

Terminal-state laws now cover arbitrary configuration data and arbitrary state
fields, including induction over arbitrary proper event/time sequences. Other
laws cover actual production selection, reservations, replay, cutoff merging,
wait bounds and reachable commitment/outcome paths. General finite-sequence accounting and defined-result preservation are now proved
from the actual production initializer and public transition, with typed supported
events, original budget/deadline, configured pending targets and monotonic
commitment. Assumptions and the compositional native proofs are documented in
`test/aikido/ai/proxy/laws/README.md`; generated traces remain independent checks.


General postlude proofs now also cover actual configured target lookup, capability
membership, ordered candidate construction, first eligibility, defined bounded
cooldown waits, capacity-group exclusion, initialization and primitive accounting.
State-schema composition covers native reservation, planning, waiting and finishing.
Outcome/schema composition and general nonterminal sequence induction now pass.
The full release-baseline coverage run, required uncached proofs/mutations and
remaining quality/docs checks are being refreshed before integration handoff.

## Request-local rate-limit refinement (2026-12-10)

The user identified Makewright's LLM semaphore/lock as a historical workaround
and requested removing it during integration. Do not preserve that wrapper as a
compatibility requirement or copy it into Aikido. Team/job concurrency and OAuth
refresh coordination retain their existing owners. No coordination between
simultaneous proxy requests, shared provider admission or durable quota service
is required for this delivery.

For an explicitly rejected rate-limited call, prefer waiting and retrying the same
target to preserve cache locality. The user selected a configurable **5,000 ms**
default threshold. When an eligible ordered alternative exists and the required
wait exceeds that threshold, prefer that fallback. Use retained Retry-After/reset
headers when available and a small bounded policy backoff when no usable delay is
available. When no eligible alternative exists, a provider wait can be used if it
fits the original request deadline and attempt budget. Do not invent an observed
header/reset when using policy backoff. Every renewed native call resolves fresh
authentication and consumes another reservation. Commitment and uncertain
acceptance retain their conservative no-replay behavior.

This supersedes the initial statement that a target is visited only once: repeated
reservations for the current target are now permitted for known rate-limit
rejections, within the same finite budget/deadline. Ordered fallback must not
return to earlier targets after advancing. Adapt the actual pure core, general
Lynx sequence proofs, property tests, local socket counts and demo to this rule.
Weighted/sticky assignment is now an independently authorized follow-up; cost/latency policies remain deferred. The accepted first-release consumer pin remains frozen until its owner adopts a successor.

Native integration should use Proxy.Client directly and reuse Makewright's scoped
credential preparation/refresh authority inside its attempt resolver. Avoid a
second outer credential preparation. Existing native request logging hooks are
separate from the retired semaphore workaround; native telemetry does not by
itself provide a byte-exact outbound request record. Keep these decisions explicit
in the final application handoff.

The native streaming acceptance boundary was refined after review of Makewright's
actual streaming route: returning a handle is not output commitment. The first
release must retry clearly rejected capacity with explicit no-response-activity
evidence on the same native handle, under the existing pure request state machine.
Any prior provider activity or ambiguous acceptance prevents replay. The SDK
supplies native response-activity facts and final response-source metadata; it
does not route attempts or invoke a status observer. Final assembly selects the
actual successful native provider builder, model and context. Socket regressions
cover HTTP, protocol/WebSocket rejection, authentication rotation, cancellation,
ambiguous activity, provenance and durable exclusion of transient credentials.

The stream implementation lives under the proxy feature: `StreamSession` owns
only transient inputs, native sources and metadata readers; `StreamSwitch`
performs lazy one-chunk consumption and acknowledges action-owned commitment;
`StreamLifetime` releases each native producer; `RequestInput` supplies private
inputs to fresh attempt workers. All target selection, reservations, cooldowns,
commitment and terminal transitions remain in `Routing` and RequestAgent actions.
No restored descriptor resumes these transient processes or their external calls.

## Native OAuth integration correction

The scoped Makewright contract review exposed an exact native-option mismatch:
ReqLLM and Makewright use `chatgpt_account_id`, while the initial proxy allowlist
accepted `account_id`. Preserve the native key without an alias or SDK fork
change. Buffered and streaming local socket regressions use an opaque synthetic
token and observe the actual selected account header. This correction leaves the
production routing/classification core and its Lean postludes unchanged.

## Supplier verification status

Local implementation and supplier release verification are complete: 34 named
production laws in 14 groups, initialized finite-sequence accounting/defined-result
proofs, all four named mutation detections, three property groups, 1,576 full-suite
tests at 88.4% coverage, development quality with zero Argus/Dialyzer findings,
docs warnings-as-errors and 182 demo tests pass on Elixir 1.19.5/OTP 28.5.0.4.
These refreshed checks include the pre-activity streaming refinement and replace
the earlier 31-law/1,564-test receipt. Exact commands/results and source hashes
are in `ai-proxy-verification.md` and `ai-proxy-source-sha256.txt`.

The diagnostic audit additionally preserves native direct-provider preparation
causes and formats older checkpointed errors lacking the new cause field. Tests
verify actual native errors and their checkpoint round-trip, without fabricating
raw malformed input that Ash itself does not include in its returned error.

GitHub-main publication identity is supplied in the handoff receipt. Makewright
package adoption and Precision integration remain under its owning lane, after
its independent recovery priority; no application or production change is implied
by these supplier results.
