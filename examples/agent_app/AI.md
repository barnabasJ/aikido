# AI agents and an orchestrated team

Open the [LiveView playground](http://localhost:4000) with `mix phx.server` from
`examples/agent_app`. Every AI role and the orchestrated team have their own
page. Start an offline or live instance, send a prompt, and inspect its topology,
model turns, results, and signal activity. Runs remain available on navigation
and reload; Stop releases the processes.

The **AI provider** form on every AI page configures the provider, model and
key once for the browser. Choose the z.ai standard or coding-plan
endpoint matching your key, save, and start any AI example. Standalone roles
use these settings; dynamically spawned workers and nested AI teams inherit
their parent's model/client configuration. Live requests resolve the encrypted
SQLite settings at the I/O boundary; snapshots and public run data contain no API key. Saved settings apply
when starting examples; restart an active example to change its configuration.
The settings and encrypted key survive server restarts for the same browser.

The command-line demo remains available from `examples/agent_app`:

```sh
mix deps.get
mix ai.demo
mix test
```

`mix ai.demo` runs entirely offline. The scripted model requests real tools;
the runtime executes callbacks, delivers signals, applies actions, and calls
the model again with the results. No provider key or database is needed.

The team resource is the top-level AI orchestrator and starts with an empty roster.
The offline demonstration creates investigation and verification squads, a focused
nested research squad, and researchers with their own helpers. All creation and
delegation use the real `agents.spawn` and `agents.delegate` AshLua actions.
Later tasks reuse these squads. Live mode lets the model choose concrete roles
under the same template, ownership and member-limit contracts.

```mermaid
flowchart TD
  Caller --> Team[ResearchTeam: AI orchestrator]
  Team --> Investigation[Investigation squad]
  Team --> Verification[Verification squad]
  Investigation --> Focused[Focused research squad]
  Focused --> Researcher[Researcher]
  Researcher --> Helper[Owned helper]
  Verification --> Verifier[Researcher and owned helper]
```

## One outside interface

`Aikido.AI.Extension` contributes the same `ask` and `cancel` generic Ash actions to a
single agent and a team. `ai do` supplies defaults, and callers can override
`model`, `client`, `system_prompt`, `max_iterations`, `tools`, and `tool_context`
through the generic `start` action arguments. `client` defaults to `ReqLLM.Generation`,
so normal callers only need a model and tools. Custom clients remain optional.
The scripted client is selected explicitly by `AI.offline/1` in demos, tests,
and the playground's offline mode. For example:

```elixir
team = Agents.research_team_start!(%{
  model: runtime_model,
  system_prompt: caller_prompt,
  max_iterations: iteration_limit,
  tools: runtime_tools
})
```

The optional startup `topology` replaces the declared member graph. Omit it for
DSL defaults, or pass `%{}` for an initially empty team. The research-team
example already defaults to an empty roster; its orchestrator creates the
necessary squads and researchers. A nested team node can supply another graph through `initial_state: %{topology: child_graph}`.

The playground exposes the system prompt and iteration limit in its creation
form. Its mode selector chooses the offline or live client. Spawned workers
inherit model/client/tools/iteration settings; their role prompts remain
separate from the orchestrator prompt.

Both resource kinds accept runtime configuration and tools:

```elixir
alias AgentExamples.{Agents, AI}

tools = AI.Tools.for_assistant() ++ AI.Tools.for_lua()
team = Agents.research_team_start!(AI.offline(%{tools: tools}))
{:ok, answer} = AI.ask(team, "orchestrate: Signals carry results")

assistant = Agents.assistant_start!(AI.offline(%{tools: AI.Tools.for_assistant()}))
{:ok, answer} = AI.ask(assistant, "Signals carry results")

Agents.research_team_stop!(team)
Agents.assistant_stop!(assistant)
```

`AI.ask/3` is an external caller helper: it subscribes before invoking the
resource's Ash `:ask` action and waits for the correlated final answer. Callers
can also use `Agents.research_team_ask/2` and `Agents.assistant_ask/2` directly
and subscribe to `ai.react.**` for intermediate state. The caller need not know
whether the resource delegates work internally. Tools run in supervised tasks;
they never block a directive executor or write agent state directly.

## Native Ash AI tool configuration

Pass Ash AI tool names at creation or per request. Different instances of the
same resource can select different tools:

```elixir
team = Agents.research_team_start!(%{
  model: runtime_model,
  tools: [:text_stats, :stamp, :run_lua, :lua_docs],
  tool_context: %{context: %{stamp_label: "workspace"}}
})

{:ok, answer} = AI.ask(team, "Signals carry results")
```

Aikido infers the source OTP app from the agent/domain, or accepts native
`tool_options` such as `[otp_app: :agent_examples]` or
`[actions: [{AgentExamples.AI.LuaSurface, [:eval, :docs]}]]`.
It calls `AshAi.build_tools_and_registry/1` once per run in an I/O task, reuses
the descriptions across model turns, and invokes the returned registry directly
for tool calls. Ash AI owns schemas, argument casting, authorization
filtering, action execution and result serialization. Callers do not build,
repackage or wrap callback functions.

The playground's example scope adapter intentionally admits only anonymous scope
or its signed browser actor and tenant, with no extra application context on
activation. The CLI hierarchy therefore uses its ordinary anonymous scope. If an
application needs additional context restored during child activation, its own
scope adapter must explicitly support that contract; the example does not weaken
its browser admission checks to accept arbitrary context.

Snapshots retain tool names and configuration. Generated descriptions and
execution functions are excluded from snapshots and rebuilt for new runs. Runtime-only functions supplied via
other native Ash AI options require application serialization/reconstruction.

Lua's outer execution/docs tools and its inner function surface are separate.
The application can derive both `AshLua.Eval.run/2` and `docs/2` entrypoints
from the same per-agent shared context. The scoped Lua integration tests cover
different per-agent manifests, matching docs, actor/tenant and durable restart.

`AgentExamples.AI.LuaSurface` uses `AshLua.EvalActions` to generate `:eval` and
`:docs`. `AgentExamples.Agents` exposes those through Ash AI as `run_lua` and
`lua_docs`. The labelled namespaces expose `analysis.text_stats` and the
team-scoped `agents.spawn`, `agents.members`, `agents.delegate`, `agents.stop`,
and `agents.remove` actions. For analysis the offline model executes:

```lua
return analysis.text_stats({input = {text = 'Lua calls Ash'}})
```

AI agents can request children and delegate work entirely through Lua:

```lua
local roster = assert(agents.members({}))
local worker = assert(agents.spawn({input = {
  name = "helper",
  template = "researcher",
  specialty = "check evidence"
}}))
return assert(agents.delegate({input = {
  member = worker.member,
  text = "Count the words in Signals carry results"
}}))
```

The host supplies the calling agent's runtime context; scripts do not pass IDs
or resource modules. An ordinary worker uses its nearest managing team and is
recorded as owner of its children. A team manages its own members, including
when that team was itself spawned by another team. The `research_team` also
offers a `squad` template for spawning `ResearchSquad`, which can then spawn its
own researchers through exactly the same Lua API. `agents.members` lists the
available templates. Children inherit the caller's model and runtime tools.

`agents.stop` stops an owned subtree but retains its desired topology;
`agents.remove` removes it. Workers manage their own descendants, while a team
orchestrator can manage all its members. Both calls go through the team's
ordinary Ash lifecycle actions. No spawning slice is added to the agents.

This exercises the actual Lua runtime, generated Ash actions, Ash AI callbacks,
and the ReAct loop. Aikido depends on Ash AI and AshLua; the example declares
those dependencies too because it uses their APIs directly. See `mix.exs` and
`mix.lock` for the selected versions and AshLua revision.

## Tools and model configuration during delegation

`team.inherit` copies selected configuration attributes into fixed and dynamic
members. The example copies tools, tool context, model, client, and iteration
limit. Worker prompts remain role-specific. `spawn_worker` explicitly uses the
calling worker's tool list and context, so its subworkers receive the same
runtime capabilities. It records an explicit owner and respects team limits.

With Lua selected, the playground and demos supply Lua management tools rather
than separate spawn/delegate model tools. Direct Ash action tools remain usable
when callers supply them instead. The demo's scripted model deterministically exercises orchestration; it is not
a language model. A live model chooses its own tool calls. Each worker accepts
one active task at a time and queues additional task deliveries. Task deadlines
also apply while waiting in that queue.
Delegation is bounded by a timeout and rejects self-delegation. Callers should
break work into bounded subtasks and inspect failures rather than retrying
unboundedly.

## Live z.ai team

Set `ZAI_API_KEY` in your shell without putting it in source files. Then:

```sh
export AIKIDO_AI_MODEL='zai:glm-5.3'
mix ai.live
```

Use a model enabled on your account. `zai:<model-id>` selects the standard
endpoint; `zai_coder:<model-id>` selects ReqLLM's coding endpoint. See the
[official z.ai quick start](https://docs.z.ai/guides/overview/quick-start) for
API access and its Coding Plan endpoint instructions.

The live entry point creates the same team with the default `ReqLLM.Generation`
client and a runtime model specification, then asks for worker-created helpers and
independent review. The key stays in ReqLLM's environment lookup. This path
requires a real account and is not part of the offline tests.

The `/examples/hooks` briefing uses the same AshLua action bindings: its
`lua_options: [otp_app: :agent_examples, labels: [:analysis]]` exposes
`analysis.text_stats` to the hook script. Each execution builds a fresh VM with
the caller's actor, tenant and application context. The VM and caller credentials
are not saved as hook configuration.

## Native proxy and safe fallback

Open `/examples/proxy` to run a single target or an explicit ordered route. The
primary synthetic endpoint returns HTTP 429; the backup returns a native model
response. The page subscribes to native ReqLLM request telemetry to show actual
local HTTP statuses, detaches its handler when the run finishes, and includes the proxy and credential-reference source. No provider account,
saved credential or live model is used. These are provider fixtures inside the
demo app, not an HTTP proxy adapter.

`AgentExamples.ProxyDemo.configuration/2` creates the typed configuration and
`ProxyDemo.run/4` uses the standalone callable API. An ordinary AI agent selects
the same configuration with `client: Aikido.AI.Proxy.Client, model: config`.
See the [proxy guide](../../guides/ai-proxy.md) for fresh scoped OAuth resolution,
reference-only checkpoints, budgets and stream commitment.
