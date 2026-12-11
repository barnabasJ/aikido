# Native model proxy

`Aikido.AI.Proxy` runs a native ReqLLM text request against one explicitly
configured target or an ordered list of safe fallback targets. Add `Aikido` to
your application's supervision tree once. Standalone callers and conversational
agents use the same temporary request resource, action pipeline and supervised
attempt workers.

## Configure targets and references

```elixir
config = Aikido.AI.Proxy.Config.new!(%{
  id: "support-models-v1",
  targets: [
    %{
      id: :primary,
      model: "openai:gpt-4o-mini",
      credentials: %{
        resolver: MyApp.ModelCredentials,
        reference: %{id: "primary-credential"}
      },
      capabilities: [:tools]
    },
    %{
      id: :backup,
      model: "anthropic:claude-sonnet-4-5",
      credentials: %{
        resolver: MyApp.ModelCredentials,
        reference: %{id: "backup-credential"}
      },
      capabilities: [:tools]
    }
  ],
  policy: %{max_attempts: 3, timeout_ms: 60_000, rate_limit_fallback_after_ms: 5_000}
})

{:ok, response} = Aikido.AI.Proxy.generate_text(config, "Hello", scope: scope)
ReqLLM.Response.text(response)
```

A one-target configuration uses the same contract with one element in `targets`.
Map input casts into these native Ash types. Targets have unique atom IDs,
`provider:model` strings, non-secret generation `options`, an `enabled?` flag,
explicit `capabilities`, and an optional `capacity_group` atom. Native model maps
and anonymous credential resolvers are not supported proxy target inputs.

The proxy freezes the full effective configuration, including references and
request requirements. Changing a revision label alone cannot replace its targets
mid-request. Required tool, structured-output and modality capabilities exclude
targets without explicit matching evidence. This evidence is an application
contract, not an availability probe. Provider-specific options belong to their
individual targets. Pinned target options override common generation options; authentication and transport controls are then applied by the worker. Endpoint `base_url` belongs only to a target, never to per-call options. Unsupported options fail explicitly.

Plain native conversations can cross providers. Cross-provider requests carrying
provider metadata or shared provider-specific options are rejected rather than
converting signed reasoning or silently dropping metadata. Same-provider histories,
native tool IDs and response metadata retain their ReqLLM representation.

Standalone calls require the Aikido runtime to be started once in the application. Pass `instance:` for a non-default runtime. The proxy owns its temporary internal request host; callers do not start a conversational agent.

## Resolve fresh scoped authentication

Implement `Aikido.AI.Proxy.CredentialResolver`. The module is application code;
its reference contains identifiers, not credentials or execution authority.

```elixir
defmodule MyApp.ModelCredentials do
  @behaviour Aikido.AI.Proxy.CredentialResolver

  def resolve(reference, scope, controls) do
    with {:ok, token} <- MyApp.Credentials.authorized_current_token(
           scope, reference.id, deadline_at: controls[:deadline_at]
         ) do
      {:ok, [access_token: token, auth_mode: :oauth]}
    end
  end
end
```

The application owns authorization, encrypted storage, OAuth refresh coordination,
revocation and proactive refresh. The proxy resolves only the selected reference,
inside the supervised attempt worker, before every proxy target call and later
model turn. Resolution consumes the original deadline. Cancellation and remaining
time are checked again before invoking the provider. Authentication failures stop;
the proxy does not refresh and replay every authentication error.

Resolver results are transient native ReqLLM authentication options (`api_key`,
or `access_token` with optional `auth_mode` and `chatgpt_account_id`). A resolver may also
return native Req `req_http_options: [plugins: [...]]` and streaming
`on_finch_request` diagnostics. These callbacks are transient worker input, never
configuration, signal payloads or checkpoints. They compose with native caller
diagnostics; the streaming-only Finch hook is omitted for buffered calls.
Applications decide what to log and export. Original resolver and provider errors remain available as transient
`RequestFailed.cause` diagnostics. Typed routing state contains normalized
observations; applications own redaction, retention and export of native causes.

A standalone call can override a configured reference for that invocation:

```elixir
Aikido.AI.Proxy.generate_text(config, "One request",
  scope: scope,
  inline_credentials: %{primary: [api_key: temporary_key]}
)
```

This still names an explicitly configured target. The override stays in the
caller's transient input and a private worker reply. It is never put into an
Aikido signal, effect descriptor, request state or checkpoint. Agent models and
durable defaults always use references. Authentication hidden in model maps,
URLs, headers or retained options is rejected. References must themselves be
non-secret data; a credential ID never grants authority.

## Use the existing agent client seam

```elixir
agent = MyApp.Agents.assistant_start!(%{
  client: Aikido.AI.Proxy.Client,
  model: config,
  tools: [:lookup_order]
}, scope: scope)
```

There is no second `proxy` state attribute. Native model casting validates proxy
maps and structs while retaining the existing direct-provider and custom-client
contracts. Current receiving scope, run/turn correlation and the original cutoff
reach the proxy explicitly. Initial, post-tool, resumed and handoff model calls
use this seam. A proxy model uses its per-attempt credential resolver. Legacy whole-model
preparation is bypassed for proxy models, avoiding a second credential resolution
phase. Direct-provider preparation retains its existing behavior.
The outer model retry loop is disabled for proxy calls. Tools remain owned by
the existing ReAct pipeline; fallback does not execute or replay completed tools.

Checkpoints contain configuration and references. Prepared callbacks, caller
scope, inline authentication and stream handles are not restored. In-flight
conversations retain the existing interrupted-run policy. Temporary proxy
requests have no automatic crash restart and restoration never replays their I/O.
A new authorized invocation resolves current credentials again.

## One budget, one deadline, conservative replay

`Policy.max_attempts` counts reservations, including failed credential preparation.
A reservation is adopted before its worker starts and permits at most one native
provider invocation. The proxy disables Req transport retries and redirects and
stream transport retries; callers cannot supply a competing retry policy.
Native WebSocket selection remains supported. A transport switch inside one
ReqLLM invocation does not reserve another proxy attempt. In particular, native
WebSocket size fallback can submit the request over HTTP before server output
is observed; `max_attempts` therefore does not count every underlying submission.
The original deadline still bounds the entire invocation. Native SDK and transport telemetry remain available to applications; proxy
reservation counts do not reconstruct every transport submission. Missing usage from a failed transport
must not be treated as measured zero. Credential resolution runs once for that
selected target call, and native negotiation uses the prepared authentication.

Fallback targets follow configured order. A known rate-limit rejection may
reinsert the current target for a bounded retry. The default budget is three
reservations; waiting itself consumes no reservation. Running out of eligible
targets is explicit even if unused budget remains. Each new request starts in
configured order by default. Weighted sticky sessions choose an initial target by
weight and retain the actual successful target across requests.

The earlier of `Policy.timeout_ms` and runtime `deadline_at` (Unix milliseconds)
bounds normalization, resolution, capacity waits, provider setup and consumption.
Time is supplied to pure decisions by I/O boundaries. Transitions never extend
that original cutoff. Native authorization/storage operations retain their own
runtime completion behavior; an elapsed cutoff prevents later provider dispatch.

Only explicitly rejected 429 capacity outcomes permit safe fallback.
Authentication, invalid requests, ambiguous timeouts, unclassified server failures
and resolver failures stop. Retry-After seconds or standard HTTP dates establish
request-local cooldowns. An observation blocks every target in its explicitly
configured capacity group; a stale observation cannot shorten a stronger block.
For a rate-limit rejection, wait and retry the current target when its delay is
at most `Policy.rate_limit_fallback_after_ms` (default 5,000 ms). Longer delays
prefer a currently eligible fallback. Without an eligible alternative, the
current target may still wait within the original deadline and remaining budget.
This preserves model cache locality for short limits. A missing or malformed
Retry-After uses `Policy.rate_limit_backoff_ms` (default 1,000 ms), without
fabricating an observed reset in the outcome. A quota-exhausted group without
reset evidence remains blocked for the request. There is no semaphore, lock or
coordination between simultaneous proxy requests. Shared durable cooldowns,
proactive quota polling and accounting remain outside this delivery.

Typed attempt outcomes include logical request, reservation, target,
configuration identity, owning run correlation, timing, classification, cooldown
and usage completeness. Unknown dispatch or missing usage remains unknown; it
is not recorded as measured zero. Observed usage is distinct from prices or
billable accounting. Duplicate and stale outcomes cannot count usage again. Deadline expiry is checked
before event acceptance, so an expired request still terminates when a stale
event arrives.

## Native streams and cancellation

```elixir
{:ok, stream} = Aikido.AI.Proxy.stream_text(config, "Hello", scope: scope)

try do
  stream |> ReqLLM.StreamResponse.tokens() |> Enum.each(&IO.write/1)
after
  ReqLLM.StreamResponse.close(stream)
end
```

The result remains a `ReqLLM.StreamResponse`; complete materialization returns a
native `ReqLLM.Response`. The proxy keeps the process owning ReqLLM's linked
producer alive and adds no unbounded output buffer. Final native metadata remains
available until closure. Consume a stream once and close it when finished.

Commitment is adopted before the first generation chunk is exposed, including
tool-call fragments. Empty heartbeats do not commit. Commitment is monotonic;
a later provider, transport or delivery failure cannot clear it. A failure after
exposed output is a partial-output failure retaining the original cause, with no replacement output.
A native stream handle returns immediately, before headers or generation content.
A clearly rejected capacity failure can retry or fall back on that same handle
when native terminal metadata explicitly establishes no prior response activity.
The five-second policy and original budget/deadline apply to those attempts too.
Prior provider activity, ambiguous acceptance and committed output prevent replay.
Final materialization uses the actual successful provider's native model, context
and response builder. Native causes and Retry-After headers remain available.

Early enumeration halt, explicit close, caller death and the original deadline
release owned work and metadata handles. Ordinary buffered callers can run the
call in a supervised task and cancel that task. Agent cancellation uses the
existing cancellable model-call owner and reaches the same request lifetime.
Cancellation cannot undo work already accepted by an external provider.

## Try the demo and run verification

Run `mix phx.server` in `examples/agent_app` and open `/examples/proxy`.
The page offers one target or primary-429-to-backup fallback, shows observed
HTTP statuses through native ReqLLM request telemetry and includes the exact source. Synthetic provider endpoints live
inside that demo app. They are fixtures, not a proxy HTTP server, and never call
billable models or read saved credentials.

Install Elan/Lean using the exact root `lean-toolchain`, then run:

```sh
mix test test/aikido/ai/proxy
LYNX_CACHE=0 mix test test/aikido/ai/proxy/laws --only laws --max-cases 1
```

Lynx is a test-only dependency pinned to an exact source revision. Laws translate
production selection, reservation, classification, cooldown and transition code;
a general theorem folds the actual public transition from the actual initializer
over arbitrary finite supported event/time sequences, preserving accounting,
identity, deadline and monotonic commitment. The proof assumptions and source
modules are documented in `test/aikido/ai/proxy/laws/README.md`. Property tests
generate configurations/events; integration tests use actual local
sockets, native agents and real checkpoint/restore. Required proof CI fails on
missing tooling or failed proofs. Proofs establish their stated properties under
Lynx's translation and runtime model, not provider availability, host authorization,
OAuth database correctness or exactly-once external effects.

## Attribute saved messages to their producing model

An application alias such as `fast` belongs in `Config.name`; keep `Config.id`
for the configuration revision. Every successful response exposes a versioned
`response.provider_meta.aikido_proxy` record containing the logical alias,
revision, selected target, provider and model, request ID, attempt number,
`initial_target_id`, `retried?` and `fallback?`. A same-target retry sets
`retried?` without setting `fallback?`; a target switch sets `fallback?`. Buffered output also carries the record in
`response.message.metadata.aikido_proxy`. Existing native metadata is preserved.

For native stream materialization, persist
`Aikido.AI.Proxy.Provenance.message(response)` after calling
`ReqLLM.StreamResponse.to_response/1`. This copies the response record onto the
message without altering its content or tool IDs. Aikido agents do this for
accepted assistant messages automatically, so the accepted-message output and
checkpointed history retain per-turn attribution. Existing historical messages
keep their original provenance even when later turns choose different targets.

`selected_model` records the route requested from the selected provider.
`resolved_model` is the canonical SDK model selected for the successful stream
source. `response_model` is the provider-reported model when the native path
retains it; it is absent when unknown. These identify the SDK/provider evidence
available to Aikido, rather than proving a provider's internal routing.
Native stream chunks also carry `metadata.aikido_proxy` before exposure, so incremental transcript events can retain attribution. Accepted handoff summary entries carry the summarizing attempt’s record.
Failed attempts are request-level outcomes, not additional message authors.
Makewright must persist the message metadata with the transcript and render this
record to display attribution; Aikido does not write its transcript database.
The record contains no endpoint, credential reference, token or resolver output.

Interrupted in-flight reservations retain an unknown dispatch count. They are not reported as zero provider invocations or zero usage, and duplicate terminal events cannot count them twice.

## Trace through the existing Ash interface

The proxy uses the same `Ash.Tracer` spans, `Aikido.Signal` trace ancestry and
`Ash.ProcessHelpers` context transfer as the rest of Aikido. Supply the host's
native tracer through `scope.tracer`, runtime telemetry configuration or Ash's
configured tracer. Makewright can use its OpenTelemetry-backed Ash tracer and
exporter without a second proxy tracing mechanism.

Request, target-attempt, credential-resolution and cooldown-wait spans carry
bounded identifiers. Both fallback attempts remain descendants of the incoming
trace. Native HTTP request preparation transfers the same context; deferred
stream consumers restore their previous context after each callback. Credential references, resolver output, tokens, request contents and
raw provider errors are excluded from proxy span metadata. Trace ancestry is
transient and is never part of `Config`, `RequestState` or message provenance.
Host configuration still owns the OpenTelemetry exporter and any upstream SDK
transport instrumentation. The pinned ReqLLM streaming transport invokes a request-scoped task-start hook
before HTTP, WebSocket or in-process work. Aikido restores the captured native
Ash context there and preserves an existing application hook. Buffered HTTP uses
the existing transient Req plugin. Deferred stream enumeration restores the
consumer's prior context afterward. Applications supply their normal Ash tracer
and OpenTelemetry exporter; no second tracing protocol is required.

### Native transport telemetry boundary

The pinned native Finch transport emits `:finch` events containing its full
request struct, including authorization headers and potentially request contents.
The proxy cannot remove those fields from events already emitted by Finch.
Telemetry handlers run in-process. Applications choose which handlers to attach,
which fields to retain and what to log or export. Aikido preserves native errors,
responses and metadata and respects the application's ReqLLM telemetry settings;
it does not force payload suppression or redact diagnostic content. Availability
to an in-process handler is not itself external export. Credential references and
transient authentication still obey the persistence boundary described below.

### Transient native generation input

The API caller retains the normalized conversation, prepared native tools and
per-call options. Each selected attempt receives that input privately. Native
responses also return privately and are exposed only after the request agent
accepts the matching successful outcome. Proxy state, typed signals and attempt
descriptors contain identities and normalized routing observations, not prepared tool
callbacks or native response contexts. Native tool callbacks remain available in
the caller's ReqLLM response and are never executed by the proxy.

### Diagnostic ownership

Native failures retain their original causes. Applications own redaction,
retention, logging and export. The proxy does not copy resolved authentication
into routing state, descriptors or checkpoints. This lifecycle guarantee is not
content scanning of arbitrary provider errors: diagnostic causes can contain
provider-returned payloads. Conversational failures and handoff diagnostics retain
those values under their normal signal, history and checkpoint contracts.
See the repository's diagnostic policy audit for the existing-code inventory.


## Weighted sticky sessions

Set `policy: %{routing: :weighted_sticky}` and give targets nonnegative integer
`weight` values (default 1, maximum 1,000,000). Weights describe the share of **new
sessions**, not the share of individual turns. Initial assignment is deterministic:
a SHA-256 digest of the non-secret session key and configured route maps to an
integer ticket in the eligible targets' cumulative weight intervals. The ticket
selector is pure, with production Lynx interval laws. The hash is a deterministic
allocation mechanism, not a proof of uniformly distributed or adversary-resistant
application session keys. Finite samples approximate relative weights.

```elixir
config = Aikido.AI.Proxy.Config.new!(%{
  id: "fast-v2",
  targets: [Map.put(primary, :weight, 1), Map.put(backup, :weight, 3)],
  policy: %{routing: :weighted_sticky}
})

{:ok, response} = Aikido.AI.Proxy.generate_text(config, messages,
  session_key: "organization-42/thread-7")
affinity = Aikido.AI.Proxy.Affinity.from_response(response)
{:ok, next} = Aikido.AI.Proxy.generate_text(config, next_messages,
  session_key: "organization-42/thread-7", affinity: affinity)
```

Persist that affinity with the conversation and supply it on subsequent calls,
including after a permitted fallback. It contains only an opaque configuration/
session digest and the selected target ID, and supports a JSON round trip.
It grants no authorization: every native call resolves fresh credentials under
current scope. Apply returned bindings in conversation order; the proxy does not
coordinate concurrent callers or own a shared session store.

Native AI agents automatically use their stable agent identity as the session key
and adopt successful affinity through their model-result actions. The binding is
saved separately from history, so tool turns, context replacement, compaction,
handoff and durable restoration retain it. To bind different agent identities to
an application thread, set `policy.session_key` to its stable non-secret identity;
that configured key takes precedence over the runtime default. When creating a new
agent identity from externally persisted conversation data, also supply its saved
binding as `ai: %{proxy_affinity: affinity, ...}` in the startup configuration.
Importing history alone is not an affinity transfer.

Only enabled, capability-compatible targets receive new assignments. Weight zero
prevents initial assignment, but does not evict an existing eligible binding or
remove that target from safe fallback. All-zero pools cannot assign a new session.
Weights may change without moving existing bindings while the configuration ID
and all other route data remain stable. Changing the revision, model, credential
reference, endpoint, capability declaration or other configuration data invalidates
the old binding. A new revision/session key is an explicit rebalance. Authorization
failure stops normally; applications revoke or replace routes through their own
authority and revision policy, rather than silently switching credentials.

The selected target is tried first; the other targets retain their configured
fallback order. Short rate limits retain it under the same five-second rule;
long limits may use eligible safe fallback. A successful fallback becomes the
session's next target. Budgets, original deadlines, commitment, ambiguous-response
safety and native stream cancellation are unchanged. No cross-request cooldown or
quota coordination is added, and stickiness does not promise provider cache hits
or connection reuse beyond native SDK support. The `/examples/proxy` playground
includes a weighted two-call session using synthetic providers.


The sticky lifecycle also has required Lynx/Lean proofs against production
`Affinity.retained/3`, `Affinity.adopt_binding/2` and `AiReact.Checkpoint` operations:
first matching eligible retention, stale-key rejection, adoption of the actual
successful binding, and preservation through projection and both restore modes.
The state core accepts arbitrary prepared contexts and token estimates. Native
response/JSON casting, hashing and durable storage I/O remain integration
boundaries. See `documentation/sticky-session-proofs-verification.md` for precise
assumptions, composed laws and mutation checks.
