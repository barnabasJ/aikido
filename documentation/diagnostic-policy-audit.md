# Diagnostic policy audit

The application owns redaction, logging, retention and export. Aikido preserves
native diagnostic values and honors the application's telemetry settings.
The repository's `AGENTS.md` records this rule for future changes.

This audit covers proxy generation, lazy streams, existing ReAct provider errors,
runtime and team errors, selector containment, team result narration, and the
inspector's history projection. It does not change Makewright.

| Area | Finding and resulting contract |
| --- | --- |
| Proxy generation | Preserve the native provider or resolver failure as `RequestFailed.cause`, alongside routing classification. The worker sends this privately to the caller; request-agent state and typed routing signals contain normalized decisions rather than SDK objects. |
| Lazy streams | Preserve native metadata errors and enumeration failure causes. Attach producing-model provenance without replacing native errors. Prior provider activity, ambiguous acceptance and committed output prevent replay; clearly rejected capacity before activity may retry on the same handle. |
| Telemetry | Remove forced `payloads: :none`. Forward application ReqLLM telemetry settings. Finch and ReqLLM invoke in-process handlers, whose subscribers decide what to log or export. Handler visibility alone is not external leakage. |
| ReAct provider errors | `ProviderRequestFailed` retains the exact original error as `cause`, together with normalized status, timeout and transport fields and recovery guidance. |
| Attempt observations | Typed attempt events carry their declared class/status/timing fields; full native failures remain available separately. A classification projection is not a replacement for the original diagnostic. |
| Native model preparation | `ModelPreparationFailed` retains the original action/type error, unexpected return, or thrown/exited reason and trace as `cause`, alongside the existing classification. Its cause may be checkpointed; the application owns retention and redaction just as for provider failures. Proxy models bypass this legacy whole-model preparation phase. |
| Tool runtime and handoff failures | Preserve the full inspected tool diagnostic in returned `cause` and the original handoff provider error in `handoff_response.cause`, alongside classifications. |
| Tool and handoff failures | Preserve original causes alongside classifications; see below for their signal/history and persistence contracts. |
| Runtime and team errors | Remove custom `Inspect` implementations that always hid reasons. Preserve reasons in diagnostic messages and tool conversions. |
| Selectors and inspector callbacks | Catch failures to keep the agent alive while returning the original exception and native stack trace. Throws/exits retain kind, reason and trace. No class-only replacement or argument stripping. |
| Team result narration | Include original exception messages and other failure terms instead of a generic missing-public-description replacement. |
| Inspector history | Remove the field-name blacklist. Retain bounded display formatting and explicit native Ash `sensitive?` projection. These opt-in UI projections do not rewrite source state, errors or telemetry. |

Credential lifecycle is a separate contract. Durable proxy configuration contains
resolver modules and references. Fresh authentication and prepared callbacks stay
at transient I/O boundaries, outside checkpoints and routing descriptors. This is
not a general-purpose content scanner: arbitrary native error bodies remain the
application's responsibility to handle.

Tests exercise synthetic provider messages, native transport errors, selector
exception payloads and stack arguments, runtime exit reasons, team failures and
field names formerly hidden by the inspector. Existing sensitivity tests continue
to check application-declared UI projection. No real credentials or billable
provider calls are used.

## Tool and handoff diagnostics

Tool-error JSON delivered by `ai.react.tool.completed` includes the inspected
original diagnostic term as `cause`, alongside the existing operator reference
and classification. `handoff_response.cause` retains the original provider error
beside its bounded type/code classification. The latter is agent state and can
be checkpointed; the former travels in a public signal and conversation history.
Applications own the retention, redaction and export of these diagnostic values,
including any request data or provider-echoed credentials they contain.

The demo's inspector, provider and Lua-delegation regression assertions follow
this same contract: untyped diagnostic values and provider causes are preserved,
while explicit schema sensitivity and bounded display placeholders remain. The
demo README describes that distinction; it no longer claims field-name filtering
or automatic removal of conversation contexts.
