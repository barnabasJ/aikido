# Architecture change: absolute AI run deadlines

## Reason and exact addition

A bounded native run needs settlement when it waits without an I/O attempt.
Added `documentation/architecture/run-deadlines.md`.
It traces the public start, timer, expiry, cancellation and restore chains. It
also documents the existing authenticated and unbound team-delivery paths that
must be distinguished in D1. The runtime guide receives an additive run-timer
paragraph. Existing unrelated design and the generic idle-delivery contract are
preserved.

## Source and version verification

Inspected owned SDK main `08fc383e05418690f89b66450a965c676a244c15` and the
candidate source in this commit. `git ls-remote origin refs/heads/main` returned
that base before edits. Checked `Aikido.AI.ask/3`, `RunState.begin_run/2`,
`HookQueue`, `CancellableTask`, `Slice`/`Checkpoint`, `AttemptTiming.System`,
`TaskDelivery`, `Team.Delivery` and the new timer modules.

Pinned lock identities: Ash 3.40.1, Spark 2.7.9, Splode 0.3.3, DurableServer
0.1.6 and ReqLLM `78ee402f5e3d4c86fdd16f5d1d5ee6c29e7c0848`. The Splode error
shape follows existing SDK errors and the installed Splode source. No lock or
pin changes. The Process timer API and native ask/delivery arities were checked
against owned source; no new dependency behavior is assumed.

## Decisions and review outcome

Clock reads belong in `CheckRunDeadline.exec/3`; reducers remain pure. This
replaces the draft review's inline action clock read while preserving its
correlation and skew behavior. A timer must bypass synchronous run-start hook
gating. Expiry ignores already-settling terminal hooks to preserve their first
terminal fact. Nil runs remain unbounded. Restore keeps `:interrupted` and never
rearms. There is no binding API.

Self-inspection found authenticated result admission already rejects a result
captured for a now-terminal receiving run. Unbound delivery can still open a
new deadline-less run. The tests preserve and expose both contracts. Their
execution and the actual application identity/teardown proof remain required.
No claim is made that the incident is fixed or that old nil runs cannot survive
an application's deployment.

Checked versions: Elixir 1.19.7/OTP 28 and Elixir 1.20.5/OTP 28. On both, the
candidate sources compile with warnings as errors and pass the focused
run-deadline test files (80 tests, 0 failures). The repository formatter check
passed on Elixir 1.19.7/OTP 28 only. Credo, Argus, Dialyzer, the
documentation build, the example application and successor CI have not run.
This report is source evidence, not a passing verification receipt.
