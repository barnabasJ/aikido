# Aikido Usage Rules

## Intent
Build reliable multi-agent systems by keeping decision logic pure and runtime effects explicit.
<!-- package.aikido.pure_actions package.aikido.runtime_separation -->

## The Bright Line
- **Actions are pure.** They return sparse attribute changes and directives and must never perform side effects. The action's return value is the **sole channel** for `agent.state` writes.
- **Side effects belong only in directives.** They mutate **no** state — neither domain (`agent.state`) nor runtime (`%AgentServer.State{}`). Results, if any, return as signals that re-enter the pipeline.
- **Type-system enforced.** `Aikido.Directive.exec/3` has no state slot in its return shape (`:ok | {:stop, term()}`).

Sole exception: middleware may stage `ctx.agent` for I/O purposes. The state/effect separation rules in this file are canonical.

## Core Contracts
- Define reducers as native Ash actions returning `Aikido.Types.ActionResult`. Set `changes` to a map for the action's own mounted resource; omitted keys are unchanged, and `nil` or `%{}` means no change. The native update action validates and adopts supplied attributes before directives execute.
- Native ReqLLM normalization of caller-supplied replacement history may generate tool-call IDs as an explicitly accepted exception for now; this does not authorize other reducer effects.
- Give distinct actions dedicated owner-local implementation modules, bound directly from their declarations. Share pure mechanics without a central action-name, signal-type or selector dispatcher; intentional union actions and wildcard observers still use one implementation each.
- Keep agent logic pure. Actions must not send messages, perform network or database I/O, spawn processes, or schedule timers. Return directives for all side effects; directives never mutate state of any kind.
- Use **Ash types** for data contracts and **Spark.Options** for DSL/configuration validation.
- Use feature-owned `Ash.Type.Enum` modules for fixed statuses, modes and policies. Reuse those types across attributes, fields and arguments; leave open-ended names, paths and tags as atoms.
- Use `Aikido.Signal` for internal envelopes and its Spark `signal`/`schema` DSL for typed payloads. Native scope and tracer context travel with the signal; pure reducers return literals and leave ID/time generation to execution boundaries. Deliver directly to agent PIDs, and return `Notify` directives for native Ash notifications and broadcasts.
- Preserve tagged tuple and structured error contracts at public boundaries.
- Use AgentServer/runtime modules for process concerns, not agent module internals.

## Public API and Persistence
- External domain command implementations live under `Aikido.Agent.Commands` in `agent/commands/` and perform runtime I/O. Agent/slice `actions/` contain pure state reducers returning `Aikido.Types.ActionResult`.
- Declare agents as `Ash.Resource`s with `Aikido.Agent.Extension`, and register them in an `Ash.Domain` with `Aikido.Domain.Extension`. `use Aikido.Agent` forwards native resource options and supplies `Aikido.RuntimeDomain` only when no domain is provided.
- Declare `route SignalDefinition, Implementation` with a native `Ash.Resource.Actions.Implementation` module. Aikido generates native reducers with state typed from the owning resource and payload arguments from the signal. Signal lists receive a native `Ash.Union`; wildcard observers receive generic `data`. Explicit native action references remain available for application-owned contracts.
- Use generated `<agent>_<action>` domain interfaces. `start` returns a reference; signal commands return processing receipts. Read live state explicitly with `inspect` or `list`; observe asynchronous completion with subscriptions or `Aikido.AgentServer.call_until/5` from an external caller.
- `Aikido` sets up runtime supervision and configuration; it does not expose agent lifecycle shortcuts. Domain action implementations use `Aikido.Durable` directly.
- Use an explicit stable root ID for recovery of the same workflow execution; use a different root ID for a new execution. `Aikido.Agent.child_id(parent_id, name)` derives escaped hierarchical names. SpawnAgent and team ownership use that derivation. Deterministic names do not replace lifecycle cleanup.
- DurableServer owns activation, snapshots and recovery. `persistence :permanent` retains a snapshot on stop; `:temporary` deletes it on stop. Both checkpoint while running. The separate `delete` action removes the durable identity regardless of retention.
- Synchronization defaults to native periodic saves (30 seconds). Start with `sync: %{mode: :periodic | :automatic | :explicit, interval_ms: ...}` to configure it; spawned children inherit unless overridden. Periodic processing receipts do not acknowledge a storage commit. Parent-binding lifecycle changes and graceful stops still synchronize.
- Use slice/agent `externalize/1` and `reinstate/1`, or agent-wide `checkpoint/2` and `restore/2`, to control snapshot content. Keep credentials and runtime-only functions out of persistent configuration. A different Ash data layer does not persist the live process state.
- Pass native Ash actor, tenant, context and tracer options at command boundaries. Authorization of a public command does not replace authorization of its reducer or tools. Use Ash tracing APIs to transfer context into custom asynchronous work.
- Supply AI tools as Ash AI tool names plus native `tool_options`. Setup builds the tool descriptions and registry once per run; callers do not wrap executable callbacks.

## Library Author Patterns
- Give every `field` and `attribute` a purpose-specific `description` inside its `do … end` block, including in examples and fixtures.
- Author actions for domain behavior; let agents orchestrate state + directive emission.
- Use `Aikido.Directives.SpawnAgent` / `Aikido.Directives.StopChild` for hierarchy, not ad-hoc child tracking.
- Use signals for cross-agent communication instead of direct process coupling.
- Keep slice state and actions isolated and composable.
- Structure multi-step functions as named operations: pipe pure transformations and use `with` for fallible native calls. Apply this to helpers, runtime code, DSL expansion, tests and examples. Expose smaller documented operations when an umbrella function mixes concerns; retain cohesive declarations and required callback names.

## QA Patterns
- Start with pure Ash action tests, then add AgentServer integration tests.
- Subscribe before triggering work; use one-shot subscriptions and process monitors for async assertions. In this repository, `AikidoTest.Case` supplies test isolation; it is not a public library API.
- Run `mix q` (`mix quality`) and coverage checks before release.

## Avoid
- Embedding runtime side effects directly in core state transition code.
- Using directives as a hidden state-mutation mechanism — they perform I/O only.
- Mutating domain or runtime state inside a directive's `exec/3` body. Ownership and cron transitions belong in their slice actions; runtime-only bookkeeping belongs in GenServer callbacks.
- Tight coupling between unrelated agent modules.

## References
- `README.md`
- `guides/`
- `test/AGENTS.md`
- `AGENTS.md`
- https://github.com/barnabasJ/aikido
- https://hexdocs.pm/usage_rules/readme.html#usage-rules

- Configure `options.tool_loop_key` with a pure bounded `{module, function, arguments}`
  only when application-specific equivalence is needed. It receives a sorted list
  of `{name, arguments, content}` completed entries and returns `{:ok, key}` or
  `{:error, reason}`. Keep loop history and termination in native Aikido; do not
  build a middleware/stateful policy process for comparison alone. Callback
  failures fail explicitly. Default comparison includes exact inputs and results.

- Tool-cycle warning messages expose `metadata[:aikido_tool_cycle_warning]` using
  the native `Aikido.AiReact.Types.ToolCycleWarning` embedded type. Validate payloads
  and actual run/turn correlation when projecting notes; never match English
  warning text. AI context is not a permanent journal: mirror through existing
  Thread.Append or application storage before handoff replaces it. No automatic
  Thread/UI projection is implied. Three complete successful cycles warn; the
  configured terminal repeat limit stays independent.

## Native Model Proxy
- Set `policy: %{routing: :weighted_sticky}` for weighted session assignment; set target weights and a stable session key. Native agents retain successful affinity in their slice state, including after safe fallback and restoration. Standalone callers persist and pass `Aikido.AI.Proxy.Affinity.from_response/1`. Weight zero excludes new assignment but permits existing affinity and safe fallback. A new configuration revision explicitly rebinds sessions; authorization is always freshly resolved.
- Use `client: Aikido.AI.Proxy.Client` with a typed `Aikido.AI.Proxy.Config` in the existing model slot. Agent configuration retains credential resolver modules and non-secret references only.
- Resolve authentication per selected native provider call under current native scope. The host owns credential storage, OAuth refresh coordination and authorization; never put tokens or anonymous resolvers in configuration, signals, descriptors or snapshots.
- The proxy owns the target-call reservation budget and original cutoff. Do not configure independent outer or transport retries. Safe proxy fallback stops for authentication, invalid requests, uncertain acceptance and committed output. Native WebSocket transport negotiation stays within one provider call and its original deadline.
- Prefer the current target for rate-limit waits up to the configurable five-second threshold; longer waits prefer eligible ordered fallback. Retries consume the same request budget and deadline. Do not add a semaphore or cross-request coordination. Proxy models bypass legacy whole-model preparation and resolve credentials per attempt.
- Preserve native ReqLLM responses and streams, close streams after use, and keep tool execution in the existing ReAct pipeline. A returned stream handle can retry explicitly rejected capacity before any provider response activity; ambiguous acceptance and committed output forbid replay. Shared quota services and an HTTP proxy adapter are outside the core.
- Install the pinned Lean toolchain and run the production Lynx laws in `test/aikido/ai/proxy/laws`; ordinary test success does not replace required proof verification.
