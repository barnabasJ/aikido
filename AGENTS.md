# AGENTS.md - Aikido Guide

## Intent
Build reliable agent systems by separating pure decision logic from runtime side-effect execution.

## The Bright Line
- **Actions are pure.** They return sparse attribute changes and directives and must never perform side effects. The runtime validates and adopts those changes through the native update action before executing directives. The action's return value is the **sole channel** for `agent.state` (domain) writes.
- **Directives are pure I/O.** They emit signals, spawn processes, schedule messages — and **mutate no state**: not domain (`agent.state`), not runtime (`%AgentServer.State{}`), nothing. Their results, if any, come back as signals that re-enter the pipeline.
- **Type-system enforced.** `Aikido.Directive.exec/3` returns `:ok | {:stop, term()}` — there is no state slot in the return shape, so a directive author cannot accidentally write one.

Sole exception: middleware may stage `ctx.agent` for I/O purposes. The state/effect separation rules in this file are canonical.

Accepted ID-generation exception: native ReqLLM normalization of caller-supplied
replacement history may generate tool-call IDs for now. Keep its current input contract; this
does not permit other runtime effects inside reducers.

## Action/Directive Design Rules
- Side effects belong only in directives. Actions must not send messages, perform network or database I/O, spawn processes, or schedule timers; return directives for that work.
- Actions are the only place that decides and applies agent state transitions. If another process needs state changed, send it a signal and let that process route the signal to an action.
- Directives should be as short as possible: one runtime effect, then return. Do not put multi-step workflows inside a directive’s `exec/3` callback.
- Directives must not call `Aikido.AgentServer.call/4`, wait for replies, inspect agent state to decide business logic, or mutate process state. Synchronous calls from directive execution can deadlock when the target is the current agent or is waiting on the current mailbox turn.
- For expensive or blocking work, use `Aikido.Directives.AsyncTask`. The task does one unit of work and returns a result signal (or `{:ok, value}` / `{:error, reason}` for the directive to wrap). The receiving action handles the result and returns the next directive if more work remains.
- For cross-agent communication, prefer existing signal delivery directives (`Emit` or app-specific cast descriptors) that deliver one signal. The receiving action owns any state changes and may queue the next signal/directive.
- Model workflows as signal chains: `action -> directive -> signal -> action -> directive`. Each action changes state at most for its own agent/slice, then returns the next small directive.
- Never use debug helpers such as `:sys.replace_state/2` in normal runtime code. If a state update is needed, expose a routed action that updates state through the agent pipeline.

## Runtime Baseline
- Elixir `~> 1.20 and >= 1.20.5` (1.20.5 or later, below 2.0)
- OTP `29.2+` (release QA baseline)

## Commands
- `mix test` (full suite; no default tag exclusions)
- `mix test --cover` (coverage gate)
- `mix q` or `mix quality` (`format --check-formatted`, `compile --warnings-as-errors`, `credo`, `argus --all`, `dialyzer`)
- `mix docs` (local docs)

## Architecture Snapshot
- `Aikido.Agent`: immutable identity/state struct and a convenience macro over `Ash.Resource` with `Aikido.Agent.Extension`
- `Aikido.Agent.Extension`: resource extension that compiles state declarations into attributes and exposes generic lifecycle/signal actions
- `Aikido.Domain.Extension`: domain interfaces named `<agent>_<action>`; start returns a reference, signal commands return processing receipts, and inspect/list explicitly read live state
- `Aikido.Agent.Commands`: dedicated native I/O implementations for public lifecycle, inspection, list and signal commands; `Aikido.Agent.CommandRuntime` contains only shared helpers
- `Aikido.Slice.Extension`: embedded resource extension; slices own their attributes, native reducer actions and routes
- `Aikido.Team.Extension`: topology and coordination on an agent resource, including nested teams and dynamic workers
- `Aikido.AgentServer`: signal routing, native Ash reducer execution, directive execution and runtime bookkeeping, hosted by DurableServer
- `Aikido.Directive`: Spark/Ash typed-struct host and execution behaviour; concrete descriptors live under `Aikido.Directives` or their owning feature
- `Aikido.Types.ActionResult`: typed reducer result containing sparse attribute changes and validated directives
- `Aikido.Durable`: keyed activation and persistence through DurableServer; the default backend is local EKV
- `Aikido.Cron`: recurring scheduling contracts and declaration compilation; `Cron.Slice` owns jobs and definitions through actions, directives and signals
- `Aikido.Ownership.Slice`: parent and child bindings, monitor acknowledgements, attachment and orphan transitions; Team owns desired topology and task coordination

## Native Ash and Spark Contracts
- Give each distinct action its own implementation module under its owner and bind it directly from the route or action declaration. Name the module for what the action does; avoid generic `Implementation` names. Do not redispatch business actions by `input.action.name`, signal type or selector options inside a shared implementation. Share reusable pure mechanics through ordinary helper functions. A single union action or wildcard observer remains one action.
- Pass an `Ash.Resource.Actions.Implementation` module to `route SignalDefinition, Implementation`. Aikido generates native reducer actions returning `Aikido.Types.ActionResult`; state uses the owning resource's schema and payload arguments use the signal's schema. Explicit native Ash action references remain available when an application owns the action contract.
- Signal lists generate a native Ash union payload selected by the matched signal type; wildcard routes receive generic `data` for observers. Mounted slices contribute their routed public signals; do not redeclare them on the agent. Set `public? false` for internal routes; public routes generate domain commands on both agents and slices.
- Let native Ash changesets and action inputs apply types, constraints and defaults. Use Spark Info modules for DSL metadata, transformers for expansion and verifiers for validation. Avoid generated companion resources, custom validation bridges and redundant accessor functions.
- Forward native Ash/Spark options in convenience hosts. Use an application domain when supplied; `Aikido.RuntimeDomain` is the agent convenience macro's default. Keep normal domain-inclusion validation.
- Pass actor, tenant, application context and tracers through native Ash scope and tracing APIs. The external command and internal reducer are separate Ash authorization boundaries; downstream tools retain their own authorization.
- Supply AI tools as Ash AI tool names plus native `tool_options`. Tool setup builds descriptions and registry once per run. Prepared callbacks are transient and are rebuilt for a new run. Start returns tool preparation; readiness constructs the first model request. Later actions construct complete model/tool descriptors directly; do not add a catch-all result rewrite pass.
- Internal messages use `Aikido.Signal`; define typed payloads with its Spark `signal`/`schema` DSL. Scope and native tracer context travel directly on the envelope. Pure reducers return literals; constructors that generate IDs or timestamps belong at I/O boundaries. Deliver to agents directly; publish native Ash notifications through directives after state adoption.
- The purity rules apply to agent/slice state reducers. Public lifecycle/signal adapters and tool implementations are I/O boundaries, not reducers; invoke tools through directives or supervised work rather than from a reducer.
- Put external domain command implementations in `Aikido.Agent.Commands` and `agent/commands/`. Their runtime I/O stays outside the reducer pipeline; agent/slice `Actions` and `actions/` contain reducers. Tool implementations remain separate I/O boundaries.

## Persistence and Completion
- DurableServer is the sole persistence/activation path. Do not introduce parallel storage adapters or an instance manager.
- Start application agents through domain actions. Lifecycle action implementations and spawning directives call `Aikido.Durable` directly; do not add a parallel lifecycle facade. Add the Aikido runtime to the application supervision tree once; agents share its DurableServer supervisor and are not linked to command callers.
- `persistence :permanent` retains snapshots on stop; `:temporary` deletes them on stop. Both checkpoint while running. The separate `delete` action removes the saved identity regardless of retention. `restart?` controls automatic crash recovery independently of retention.
- Synchronization defaults to native periodic saves (30 seconds). Start with `sync: %{mode: :periodic | :automatic | :explicit, interval_ms: ...}` to configure it; spawned children inherit unless overridden. Periodic processing receipts do not acknowledge a storage commit. Parent-binding lifecycle changes and graceful stops still synchronize.
- Use paired `externalize/1` and `reinstate/1` callbacks for path state, or paired agent-wide `checkpoint/2` and `restore/2`, to control snapshot content. Keep credentials and runtime-only closures out of persisted configuration. A separate Ash data layer does not persist the live agent automatically.
- Local EKV requires its disk to survive; it does not by itself provide machine-loss protection. Recovery does not replay external effects or resume in-flight Lua VMs.
- Subscribe before triggering asynchronous work. Use one-shot subscriptions or `Aikido.AgentServer.call_until/5` from external callers. Never poll for completion, and never wait for completion inside directive execution.

## Source organization
- Use feature-first namespaces and paths: `Aikido.FSM.Slice` in `fsm/slice.ex`, with sibling `Actions`, `Signals`, `Directives`, `Changes` and `Types`. Put Spark extensions at `<Feature>.Extension` with their transformers and verifiers beneath them.
- Keep feature-specific contracts and implementation beneath their owning resource or feature. Put native implementations in `Actions` and `actions/`, concrete signal definitions in `Signals` and `signals/`, and effects in `Directives` and `directives/`. Keep shared helpers beside these folders and reusable signal infrastructure under `Aikido.Signal`.
- Keep each Ash extension's metadata, transformers and verifiers beneath that extension. Retain genuinely reusable actions, directives and runtime contracts in their shared subsystems.
- Place example resources beside their own implementation and signal files. Keep source-viewer paths and categories aligned with the declared native contracts when files move.

## Standards
- **Redaction is application policy.** Aikido is a framework: preserve native provider responses, metadata, errors and diagnostic causes. Do not silently scrub payloads, replace original errors with generic text, add credential-name blacklists to diagnostic projections, or force telemetry payload suppression. Do not describe fields available to an in-process telemetry handler as an external data leak without evidence of an actual logging or export path.
- `:telemetry.execute/3` invokes registered handlers in-process; subscribers decide what to inspect, retain, log or export. Applications own their exporter settings and redaction rules. Framework code must respect those settings rather than impose a second policy. Explicit application-declared Ash sensitivity and explicitly requested UI projections may be honored; they do not justify rewriting the underlying values.
- Credential lifecycle boundaries are separate from redaction: retain credential references in durable configuration, resolve authentication transiently at I/O boundaries, and keep tokens and runtime callbacks out of checkpoints and routing state. Preserve original diagnostics for the caller through transient channels when they do not belong in domain state. Normalized routing classifications may accompany an original cause; they must not erase it.
- Write the project name as **Aikido** in UI copy and prose. Keep native code identifiers, package names, paths and URLs in their canonical form.
- Break multi-step logic into helpers named for the operations they perform. Pipe state through pure transformation steps and use `with` for steps that can fail. Apply this to helpers, runtime code, DSL expansion and examples as well as reducers. Expose smaller documented operations when an umbrella helper mixes concerns, rather than inventing another vague wrapper. Keep cohesive declarations and required behaviour callback names.
- Name helper modules for the data or lifecycle they own, and keep only operations with that shared responsibility together. Separate policy checks from unrelated cleanup or runtime effects; avoid generic names such as `Completion`, `Context` or `Execution` when a concrete subject can be named.
- Give each operation one canonical name. Call shared operations directly instead of adding differently named forwarding helpers; keep adapters only when they perform a distinct conversion or policy step.
- Keep Ash reducer actions pure: the same input returns the same attribute changes and directives
- Directives mutate **no** state — neither `agent.state` (domain) nor `%AgentServer.State{}` (runtime). State changes flow through the action's return value; runtime bookkeeping flows through GenServer callbacks and `process_signal/2` cascade callbacks
- Use **Ash types** for data contracts and **Spark.Options** for DSL/configuration validation
- Define fixed statuses, modes and policies with feature-owned `Ash.Type.Enum` modules and reuse them across contracts. Keep extensible names, paths and tags as atoms.
- Preserve tagged tuple and structured error contracts at public boundaries
- Keep cross-agent communication on signals/directives, not ad-hoc process messages
- Use the Spark formatter's DSL rules and omit parentheses on DSL keys. Declare every `field` and `attribute` with `do … end`, including a description explaining its purpose. Keep examples and test fixtures consistent. Use multiline heredocs for multiline documentation and scripts.
- Comments describe current behavior; omit retired task numbers, ADR references and migration history.

## Testing and QA
- Prefer pure agent tests first, then AgentServer/runtime integration tests
- Use helpers from `test/AGENTS.md` (`AikidoTest.Case`, `AikidoTest.AgentWait`, `AikidoTest.LifecycleWait`) for async assertions
- Avoid `Process.sleep/1` in tests; assert eventual state/event behavior

## Public Repository Messages
- Before publishing, inspect the target repository visibility. If visibility is unknown, apply the public-repository procedure.
- Public PR, issue, discussion, commit and release messages describe only this project's technical problem, change, migration and public validation evidence.
- Keep private consumer or project names, tracker identifiers, internal paths, reports and infrastructure out of public messages.
- Before publication, verify that commit author and committer use the user's established public identity and that branch and tag names are public-safe. Keep private bot names, domains and project identifiers out of that metadata; use no invented identity.
- Prepare the exact message in a file. Read the whole text and check it for private content before publishing. Use that reviewed file as the source of the published message.
- State only validation that ran, with its actual result. Keep internal coordination and evidence in the private workspace.

## Release Hygiene
- Keep dependency ranges stable; change them deliberately and verify compatibility.
- Use Conventional Commits
- Update `CHANGELOG.md`, guides, and examples for behavior/API changes

## References
- `README.md`
- `usage-rules.md`
- `guides/`
- `test/AGENTS.md`
- https://github.com/barnabasJ/aikido
