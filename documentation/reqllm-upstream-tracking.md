# ReqLLM upstream tracking

Aikido inherited an exact pin to `barnabasJ/req_llm` at
`c202c20c8eafc2a438969d4295d0b0ba2543c125`. That fork adds an absolute request
cutoff, bounded transport/retry waits, request-owner cancellation, typed total
expiry. These keep queued work and native provider calls within an agent's original
deadline. The inherited HTTP status callback has been removed; applications can
subscribe to native ReqLLM request telemetry instead.

The official upstream `agentjido/req_llm` was freshly fetched at
`56a74261042f20f1ce638ff6c92ecf35eec8d0bf`. It is 138 commits ahead of the common
base, including a newer native request runtime; the old fork has five additional
commits. Upstream's relative `total_timeout` does not provide the fork's absolute
cutoff and request-owner cancellation contracts. Replacing the dependency without adapting those
contracts would drop behavior Aikido currently uses.

Published fork main is `78ee402f5e3d4c86fdd16f5d1d5ee6c29e7c0848`.
The port is based on that current upstream, retaining its native runtime
and OpenTelemetry context handling. Internal deadline removal is centralized at
the upstream provider adapter boundary. The additional request-scoped
`on_stream_task_start` hook lets Aikido restore native Ash context inside streaming
HTTP, WebSocket and in-process workers without a replacement transport or a
parallel tracing protocol. It is transient and absent from durable model config.
The fork also makes native WebSocket sessions trap owner exits so their existing
termination callback closes the unlinked socket client. A real TLS regression
reproduces the leak without that change and verifies peer closure with it.

Native terminal metadata also records prior response activity, including accepted
wire events that decode to no public chunk. Pure error markers alone do not
establish activity. Optional `response_source` metadata lets native final response
assembly use the actual successful provider's model/context and response builder
when a caller supplies a composite stream. These are native data facts; attempt
selection, retry, fallback and commitment remain Aikido's responsibility. No status
observer or routing callback is added.

Prefer upstream facilities and keep fork-only changes limited to these contracts.
Before changing the fork, fetch upstream, check equivalent native facilities,
port only what remains necessary, and run offline SDK and Aikido checks. Retain
exact Git pins and preserve published history when updating the fork's main
branch. Aikido and the demo pin that published commit exactly. The SDK passes 6,296
offline tests, its native quality gate and docs warnings-as-errors. The buffered
path has a regression ensuring stream hooks never become Req options or provider
request-body fields. Publication and commands are recorded in the verification report.

A one-time reminder is scheduled for December 28, 2026 at 10:00 Vienna time to
review the remaining delta and decide whether to submit upstream PRs or work
with ReqLLM's maintainers on a design they prefer.
