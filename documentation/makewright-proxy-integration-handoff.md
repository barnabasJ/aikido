# Makewright Precision proxy integration

## Package candidate

The Aikido implementation is in the isolated `codex/ai-proxy` worktree at
`/home/joba/sandbox/jido/tmp/worktrees/ai-proxy`, based on verified GitHub main
`025c89281d96ccd253cefa0a7a48be2c7e4d41ce`. Publication and final release-gate
results are recorded in `ai-proxy-verification.md`; this document alone is not
a production deployment notice. The final source manifest is
`ai-proxy-source-sha256.txt`.

Aikido and its demo pin published ReqLLM fork main exactly at
`78ee402f5e3d4c86fdd16f5d1d5ee6c29e7c0848`. It tracks official upstream
`56a74261042f20f1ce638ff6c92ecf35eec8d0bf`. Retained changes provide total-deadline
and cancellation handling, a transient task-context callback for native Ash
tracing, native WebSocket owner cleanup, response-activity facts and final native
response-source metadata for composite streams. The redundant HTTP status observer
was removed. See `reqllm-upstream-tracking.md`; the December 28 upstream-review
reminder already exists.

## Integration contract

1. Start the Aikido runtime once in the application supervision tree. Keep the
   existing native agent/domain lifecycle and authorized invocation scope.
2. Put a typed `Aikido.AI.Proxy.Config` directly in the existing `model` slot and
   set `client: Aikido.AI.Proxy.Client`. Start with one target or ordered safe
   fallback. Set `Config.name` to the logical alias and `Config.id` to its revision.
3. Implement `Aikido.AI.Proxy.CredentialResolver.resolve/3` in Makewright. The
   arguments are a reference map, current native scope and keyword controls with
   the original `:deadline_at`. Native authentication keys are `api_key` or
   `access_token`, `auth_mode`, and optional `chatgpt_account_id`; preserve the
   explicit OAuth account selection. Authorize that scope and resolve/refresh through
   Makewright's existing encrypted credential service. Return transient native
   authentication options or the original error. Keep resolver modules and
   reference identifiers in configuration; keep tokens and callbacks out of it.
4. Retain the accepted native message's `metadata.aikido_proxy` during transcript
   persistence. It records selected target/provider/model, provider-reported
   model when available, alias/revision, request/attempt identity and fallback.
   For standalone stream materialization, persist
   `Aikido.AI.Proxy.Provenance.message(response)`. Agent accepted messages already
   carry that metadata. Keep it through JSON atom/string key conversion and reads.
5. Pass native Ash scope and tracers through the existing application boundary.
   Aikido transfers native context through signals, workers and deferred stream
   callbacks. Makewright owns OTel exporters, retention and redaction. No second
   framework-level scrubber or status-observer hook is required.
6. Update the package's own GitHub main and the parent application's exact gitlink
   or dependency pin through the owning review flow. A local path dependency or
   Docker copy is not evidence that package bytes are mirrored. Verify the final
   package SHA on GitHub and the same SHA in the integration build.

One request budget counts reserved native target calls, including failed
credential preparation. Native WebSocket size fallback stays inside a reservation
and the original deadline, and can cause another wire submission before server
output. It is not a second proxy routing attempt. Independent HTTP/stream and outer
model retries are disabled. After generation commitment, the proxy cannot switch
targets. Missing failed-call usage remains unknown; this is not billing accounting.

## Precision adapter verification

Use synthetic providers and credentials. Verify the actual authorized Precision
entry path, ordinary/tool/handoff turns, buffered and native streaming output,
primary rejected-capacity fallback, forbidden/uncertain errors, cancellation and
socket cleanup. Check one resolver call per selected native target call, rotated
credentials on later turns, revoked scope and restore/new-run authorization.
Checkpoint/restore must retain references and avoid replaying in-flight effects.
Prove that persisted messages round-trip producing-model metadata and that native
Ash/OTel ancestry reaches transport workers. Keep direct-provider/custom-client
regression coverage. Run the application's scoped/full gates through its owner.

## Coordination state

The user authorized collaboration with the existing Makewright orchestrator in
chat `01a23fa7-0841-7333-aa89-91a455a22d46` (Makewright Orchistrator), and requested
integration with the Precision team. That orchestrator owns the application lane,
publication flow and its active deployment/recovery work.

The owning orchestrator reports main/bootstrap `61376734` serving and healthy,
with held replacement commands still under diagnosis. The detailed source packet
was acquired from canonical main `2fd8270d0545c406dea68bccf2b06d69d030cb03`;
refresh those source seams through the owner before application adoption. Earlier local `f140f2c2`
source was historical and is not integration authority. Current source evidence
and public signatures are recorded in the shared packet:
`/mnt/storage/sandbox/logseq-mcp/tmp/thin-proxy-integration-context-20261210/CURRENT-HANDOFF.md`
and the superseding user decisions in `CURRENT-DECISIONS.md` beside it. The
frozen recovery producer is not an integration checkout. The application owner
controls current recovery priority and admits the actual implementation lane;
a supplier receipt does not allocate a checkout or authorize a runtime change.

Use direct `Proxy.Client`. Remove Makewright's historical LLM semaphore/lock and
outer execution/retry wrapper during integration. The per-attempt resolver must
compose the existing `AgentConfig.prepare_model/2` receiving-authority and OAuth
refresh path, not accept an arbitrary credential ID. Proxy models bypass legacy
whole-model preparation. Direct-provider preparation failures preserve their
original native causes; formatting remains compatible with checkpointed errors
from before the cause field existed. Existing exact-request diagnostics can be supplied
transiently by the resolver through native Req plugins and streaming
`on_finch_request`; telemetry alone is not byte-exact request logging.

The native journal/projection must preserve `metadata.aikido_proxy`, including
`initial_target_id`, `retried?` and the actual target-switch `fallback?` flag.
Projection's binary/LLMDB-only model identity handling needs an application
adapter. Native ProviderTrace remains the Ash tracing seam; configured OTLP
exporters or deployed SigNoz have not been independently established here.

Per-request rate-limit behavior uses an inclusive configurable 5,000 ms threshold:
short waits retry the current target; longer waits prefer an eligible fallback.
The default budget is three reservations and unknown-header backoff is 1,000 ms.
No semaphore, lock or cross-request quota service is added. Explicit capacity
groups prevent aliases on one subscription from being presented as independent
capacity within the request. Native streams return immediately. A clearly rejected capacity failure before any
provider response activity can retry or fall back on the same handle. Ambiguous
acceptance and committed output forbid replay. Final native response assembly
uses the actual successful model, context and provider builder. Preserve both the
configured target and resolved native model in transcript provenance.

No application files, live credentials, providers, models or production settings
were changed by this package implementation. Final frozen GitHub-main supplier
receipts are required before the application owner adopts exact package pins.

## Follow-up after the first integration handoff

Weighted, round-robin and cost/latency policies remain subsequent work. Weighted
assignment must be session/thread-sticky: assign a target once, preserve locality
across turns, and retain a permitted successful fallback until an explicit
rebind/configuration policy changes it. Persist affinity identifiers only and
resolve authentication freshly. The complete requirements and acceptance cases
are in `ai-proxy-implementation-plan.md` under follow-up routing algorithms and
session stickiness/cache preservation. Do not expand the first release with them.
