# Ash agent example app

A standalone OTP app using the Aikido checkout two directories above it. Its
`AgentExamples.Agents` Ash domain is the public interface to agent and team resources.
No external database, network services, or model API keys are required.

The playground's scope adapter binds a signed browser identity when an agent
starts. From `iex -S mix`, the existing counter demonstrates the generated
read-only identity command:

```elixir
alias AgentExamples.Agents
scope = %{actor: %{id: "demo-browser"}, tenant: "playground"}
counter = Agents.counter_start!(%{}, scope: scope)
true = Agents.counter_execution_identity_matches!(counter, scope: scope)
false = Agents.counter_execution_identity_matches!(counter,
  scope: %{scope | actor: %{id: "another-browser"}})
Agents.counter_stop!(counter, scope: scope)
```

The query checks the running activation's actor and tenant, including for team
members. It returns no private scope or credentials and does not prove token
freshness. Agents started without an authenticated actor return false.

The example app directly selects the EKV cleanup optimization from
[`barnabasJ/ekv`](https://github.com/barnabasJ/ekv/pull/1), commit
`648a3db4e1f788acde88a75a3f59c4f55213e58c`. This is an unmerged fork change
for review; it avoids the periodic cleanup scans measured in the large Quicksort
runs. Aikido itself retains an optional released EKV version range. To compare
against released EKV, replace the example app's Git dependency with
`{:ekv, "~> 0.4", override: true}` and resolve dependencies again.

Start the browser playground from this directory:

```sh
mix deps.get
mix phx.server
```

Open [localhost:4000](http://localhost:4000). Every example has its own LiveView
page with a description, a state/workflow visual, interactive controls, and a
live signal inspector. Each page also includes the exact source definitions,
with independent code accordions: agents and slices open initially, typed signal
definitions, actions, directives, and supporting modules closed. The headers show module names and
source paths; live updates preserve your open/closed choices.
Each URL maps to its own LiveView module under `lib/agent_examples_web/live/`.

Try `/examples/proxy` for one model target or explicit safe fallback using
synthetic local providers. Observe HTTP 429 followed by 200 without a provider
account, and inspect the credential-reference and production routing source.
The rejection supplies `Retry-After: 30`, above the configurable five-second
threshold, so a ready backup is preferred. Shorter waits retry the current model
within the same request budget to preserve cache locality.

Try `/examples/cron` to start and pause a clock sending real recurring signals.
Try `/examples/verified-team` to delegate a background evidence check, observe the
lead waiting without spending a continuation, then check and record the result. It composes existing Team assignments, blocking Todos and an
ordinary scoped evidence tool, using the shared provider for both agents in live mode.
The telemetry link opens `/dashboard/aikido`: actual local processes and cluster
membership are shown separately, with I/O tasks, retained signal/directive totals,
bounded current-work samples, active provider requests, timings, tokens and cost.
These observations start with the application rather than when a chart is opened.
Request history excludes prompts, responses and credentials; unavailable pricing
is labelled explicitly. The Metrics page remains available for event charts.
Try `/examples/checkpoint` to checkpoint a counter, make an unsaved change, crash
the agent with a signal, then restore the same ID. Checkpoint now uses a graceful
stop and reactivation; Crash agent calls `Process.exit(self(), :kill)` through a
directive, skipping the final save. This scenario disables automatic restart and
uses a one-hour periodic interval so the checkpoint boundary is visible.

The inspector follows child/team signals via `Aikido.Inspector.attach/3` with
`include_children?: true`, including Quicksort's short-lived partitions. Its
Actions tab displays actual native Ash action spans and durations. The last 100
projected events are retained across the attachment; older events can be replaced
between batches during large sorts.
Page modules compose regular Phoenix function components. Reusable controls and
panels live under `lib/agent_examples_web/components/`; interactive components
provide `on_mount` hooks for their events. There are no LiveComponents.
`ExamplePage` shares run startup, shutdown and subscriptions and installs the
provider, source-definition and inspector hooks. `TeamTree.on_mount` owns tree
selection, while Quicksort's session hook owns sorting progress and restart.

For example, a checklist page only mounts its lifecycle and controls, then
renders the component:

```elixir
use Phoenix.LiveView, layout: false
import AgentExamplesWeb.ExampleComponents, only: [page: 1]
import AgentExamplesWeb.Components.Checklist, only: [checklist: 1]
on_mount {AgentExamplesWeb.ExamplePage, "checklist"}
on_mount {AgentExamplesWeb.Components.Checklist, :default}

def render(assigns) do
  ~H"""
  <.page {assigns}><.checklist run={@run} /></.page>
  """
end
```

Conversation controls, Markdown, hook context, diagrams, agent details, provider
settings and source definitions are shared across examples. Function components
receive their data as attributes; their hooks keep interaction state in the
hosting LiveView.
`Components.UI` provides the smaller shared building blocks: panel headings,
Markdown or plain-text messages, todo rows, tool-call details and tree navigation.
The feature components compose these pieces rather than copying their markup.
`Aikido.Inspector.CodeBlock` shares highlighted source and escaped code/data rendering.
The inspector components, history projections, CSS and browser hook come from the
Aikido package. LiveView is an optional package dependency; see
`Aikido.Inspector.Components` for integration outside this playground.
Inspector rows, identity popups, view controls, and state diffs are independently
renderable function components, as are individual approval cards, delegated
tasks, and source definitions.
The index links to every example page. No Node installation,
asset build, database, or API key is needed for offline mode.

Model tools are configured per example in `Catalog`. The research team and Lua
permissions examples require their Lua tools in both offline and live modes.
Tool refresh, verified work, resilience and checkpoint recovery use fixed tool
policies. Other AI examples offer **Enable Lua scripting tools** to add `run_lua`
and `lua_docs` alongside their direct tools. Lua lifecycle hooks and task approval
continue to run in either mode. Required and fixed policies are also enforced
when starting through `Playground`, regardless of submitted toggle values.

| Page | Browser interaction |
| --- | --- |
| `/examples/adaptive-tools` | Prepare application-selected tools; refresh during setup and queue a message |
| `/examples/lua-permissions` | Change the Lua function surface and inspect actor/tenant propagation |
| `/examples/verified-work` | Deliver a task and todo atomically; inspect verifier feedback and conversation evidence through bounded continuation |
| `/examples/resilience` | Exercise deadlines, retries, cancellation and tool loop guards |
| `/examples/recovery` | Stop/start the same permanent identity and verify retained conversation |
| `/examples/counter` | Add, increase/decrease through one typed union handler, and count every signal |
| `/examples/checklist` | Add and complete items; inspect progress |
| `/examples/notebook` | Append notes to the embedded journal |
| `/examples/worker` | Submit background work and receive its result |
| `/examples/team` | Inspect fixed members and send signals to the counter |
| `/examples/nested-teams` | Inspect the fixed home squad, spawn/remove subteams, and signal their counters |
| `/examples/assistant` | Chat with a tool-equipped assistant |
| `/examples/hooks` | Run synchronous and asynchronous Lua lifecycle hooks |
| `/examples/hook-requests` | Approve or deny each new task before any model request; approval is never reused |
| `/examples/conversation` | Stream responses, retain history, and try todo-gated completion |
| `/examples/researcher` | Try the research role independently |
| `/examples/reviewer` | Try the review role independently |
| `/examples/research-team` | Run orchestration and watch dynamic workers appear |

The nested-teams page builds one mixed ownership tree. Choose an agent or team
in **Parent node**, choose **Agent** or **Team**, and spawn a child. Repeat at
any depth: for example, `lead → helper → branch → inner` mixes a fixed agent,
a dynamic agent, and two dynamic teams. The fixed `home` team can independently
spawn dynamic workers in the same tree. The nearest team's `add_member` action
manages creation, with the selected agent recorded as `owner`. Agents need no
spawning slice or additional signal declaration. Stopping the root stops every descendant.

Lua hooks call the application-owned `approvals.review` AshLua action. The action uses the native actor scope for browser ownership and waits in the hook task. Hooks persist Lua source and serializable surface configuration only, with no Elixir callback field.

Runs belong to a signed browser session and survive navigation and reloads.
They are held in memory until you stop them or stop the server. The Stop button
releases the example's processes, including team descendants. The server binds
to the local machine; use `PORT=4001 mix phx.server` to choose another port.

AI pages default to a scripted offline model. To use a real provider, open any
AI example and use **AI provider · shared by all AI examples**:

1. Choose **Live · your provider**.
2. Select **z.ai · standard API** or **z.ai · coding plan** for the key you have.
3. Enter your model ID and API key, then select **Save AI settings**.
4. Start an example and send a task. All AI examples and their fixed/dynamic
   workers use this browser session's saved provider settings at startup.

The provider list comes from ReqLLM's registered providers. Provider, model and
mode are saved per signed browser identity in AshSqlite. AshCloak encrypts API
keys; ordinary reads do not decrypt them, and the form never renders saved keys.
Agent checkpoints retain only the browser credential reference. Restarting the
server or browser retains these settings; clearing the browser cookie creates a
new identity. Restart an active example after changing provider or model.
An empty key field keeps the saved key for that provider. The z.ai standard and
coding-plan entries share one account key; provider environment keys such as
`ZAI_API_KEY` can also be used when saving.

The example creates `.local/settings.sqlite3` and a random 32-byte
`.local/credential.key` automatically, and applies native Ecto migrations at
startup. Both files are gitignored. The directory is restricted to its owner
(mode 0700), and the vault key uses mode 0600. Preserve both files to retain
credentials: the key is needed to decrypt the database. This protects the database
when copied alone; it does not protect against someone who can read both files.
Set `AIKIDO_EXAMPLES_SETTINGS_DIR` to choose another local directory. Tests use
an isolated temporary database and vault key. This is example-app configuration
storage; agent persistence continues to use DurableServer.

Live mode uses native ReqLLM for every AI page, including streaming pages.
The resilience page keeps deterministic retry/wait simulations in offline mode;
its live mode uses provider-appropriate timeouts and prompts for the loop-guard
scenarios. The Lua checkbox controls whether Ash AI/AshLua tools are added to
ordinary assistants; specialized scenarios retain their dedicated tool sets.
See [AI.md](AI.md) for tool and provider details.

The command-line demos are also available:

```sh
mix deps.get
mix format
mix demo
mix test
iex -S mix
```

Elixir 1.20.5 and OTP 29.2 or later are required. The app includes `Aikido` in its supervision tree, starting the default
`Aikido.Default` runtime. Agent resources use it automatically. The demo prints results and stops
its own agents, so it can be run repeatedly. It reserves IDs beginning `demo-`.

The [AI examples](AI.md) include standalone assistants and reviewers, plus a
research orchestrator that creates squads, nested teams and specialist workers
as work requires. They demonstrate native Ash AI tool configuration and an
AshLua tool surface. Run `mix ai.demo`
offline or `mix ai.live` with a z.ai key.

## Examples

| Resource | What it demonstrates | Domain calls |
| --- | --- | --- |
| `AgentExamples.Counter` | Typed signals, a shared union handler, and a wildcard counter | `counter_start`, `counter_add`, `counter_list`, `counter_stop` |
| `AgentExamples.Checklist` | Multiple commands and business errors without state changes | `checklist_add`, `checklist_complete` |
| `AgentExamples.Notebook` | Own state plus an embedded Ash journal slice | `notebook_append` |
| `AgentExamples.Worker` | An action returns AsyncTask; a result signal routes to another action | `worker_run` |
| `AgentExamples.Team` | Child agents, asynchronous signals, and lifecycle cleanup | `team_start`, `team_send`, `team_stop` |

Every generated interface also has a bang version. The resource's signal action
arguments are Ash types, so invalid inputs fail before producing a signal.
Agent state uses `schema do` blocks with native Ash `attribute` declarations.
The transformer installs them as resource attributes; no separate state module is needed.

Each signal defines its payload once with `use Aikido.Signal` and a `signal do`
block containing its type, source, and schema. Each attribute uses a `do/end`
block with a description of its role. Agent declarations bind that
contract directly to an Ash action implementation:

```elixir
route AgentExamples.Counter.Signals.Add, AgentExamples.Counter.Actions.Increment

route [AgentExamples.Counter.Signals.Increase, AgentExamples.Counter.Signals.Decrease],
      AgentExamples.Counter.Actions.Adjust

route "**", AgentExamples.Counter.Actions.CountAll
```

The public `add` command receives the fields declared by its signal. The list
route gives `Adjust` one native `Ash.Union` value whose tag identifies increase
or decrease. The wildcard receives arbitrary signal data and increments
`signals_seen`, including a notice with no specific handler. Generated reducers
use the owning state schema and each signal's payload types; the example agents
do not repeat those contracts in manual action declarations.

The formatter imports Aikido's generated `locals_without_parens` rules and Ash's
DSL rules. From the repository root, `mix spark.formatter` regenerates Aikido's
list, and `mix spark.formatter --check` checks it against the DSL extensions.
Root `mix format` also covers this example application.

## Try the domain

```elixir
alias AgentExamples.Agents

counter = Agents.counter_start!(%{id: "my-counter"})
counter = Agents.counter_add!(counter, %{amount: "4"})
counter = Agents.counter_inspect!(counter)
counter.count # => 4

notebook = Agents.notebook_start!(%{id: "my-notebook"})
notebook = Agents.notebook_append!(notebook, %{text: "Hello from an Ash slice"})
notebook = Agents.notebook_inspect!(notebook)
notebook.journal.entries # => ["Hello from an Ash slice"]

Agents.counter_stop!(counter)
Agents.notebook_stop!(notebook)
```

Start and signal actions return compact references and receipts. Inspect state
explicitly, or list live snapshots with filters:

```elixir
Agents.counter_list!(%{filter: [id: "my-counter"]})
```

Teams also accept their full initial topology in the start call:

```elixir
team = Agents.team_start!(%{
  topology: %{
    "counter" => %{resource: AgentExamples.Counter, initial_state: %{count: 10}},
    "worker" => %{resource: AgentExamples.Worker, depends_on: ["counter"]}
  }
})
Agents.team_stop!(team.id)
```

## Read the code

Start with [the domain](lib/agent_examples/agents.ex), then
[Counter](lib/agent_examples/counter.ex) and its
[Add](lib/agent_examples/counter/signals/add.ex),
[Increase](lib/agent_examples/counter/signals/increase.ex), and
[Decrease](lib/agent_examples/counter/signals/decrease.ex) signals and
[pure action](lib/agent_examples/counter/actions/increment.ex). Resource files sit
beside their own `signals/`, `actions/` and, when needed, `directives/` folders.
The module namespaces match those folders. Compare
[Notebook](lib/agent_examples/notebook.ex) with its
[embedded Journal](lib/agent_examples/journal.ex).
[Work](lib/agent_examples/worker/actions/work.ex) shows the complete asynchronous
signal chain; its uppercase task is a local stand-in for one blocking tool call.
[Demo](lib/agent_examples/demo.ex) subscribes before sending work so it can
observe completion through subscriptions. The tests cover these behaviors.

Actions return the next state. Directives perform I/O and return promptly.
Results return as signals; a receiving action decides the next transition.
The demo and tests make synchronous calls as external clients, never inside
directive execution.

Agent state changes run in processes. With the default `persistence :permanent`,
stop retains the snapshot; `persistence :temporary` deletes it on stop. The
separate `delete` action removes saved state in either mode. Live snapshots can become stale as new
signals arrive. See the repository's
[Ash integration guide](../../guides/ash-integration.md) and
[runtime patterns](../../guides/runtime-patterns.md).

The default runtime uses DurableServer with a local EKV store under
`_build/aikido_durable`. Configure `{Aikido, durable: [data_dir: "priv/agent-state"]}`
for a stable directory, or supply a shared DurableServer backend. Agent and
slice serialization callbacks remain supported.

The signal-team, nested-teams and research-team pages share a live ownership
tree. Nodes show names and status colors; teams have larger nodes. Select a node
to open its current state, task, model-turn count, tool inputs/results and answer.
Existing AgentServer subscriptions update the diagram and open popup without
polling. Enter opens a focused node, Escape closes the popup, and branch focus
with parent/root navigation explores deeper teams. Each diagram shows at most
80 nodes across four levels; the underlying team is not limited by that view.
“Tool calls pending” includes time spent in gates or delegated work; it does not
claim that a tool is executing CPU work.

In the team example, **Run Lua script** is the model-facing `run_lua` tool. AshLua
exposes the domain's `agents` namespace: `members`, `spawn`, `delegate`, `stop`
and `remove`. For example, `agents.delegate({input = {member = "analyst",
text = "Review this evidence"}})` runs the scoped Ash delegation action. That
action sends a task signal through the team; the teammate's answer returns as a
correlated result signal. The tool task waits, while agent mailboxes stay responsive.
Expand a tool entry to inspect its script/input and result. Tool failures remain
marked **Failed** even if the model subsequently completes the conversation.
The model-facing `run_script` action invokes AshLua's native `eval` action and
turns its non-nil error envelope into a typed `lua_script_failed` tool failure.
This preserves structured VM/action details and recovery guidance, and lets the
agent's configured consecutive-error safeguard count failed scripts. Native
`eval` retains its `{result, error}` contract; an ordinary returned value that
contains an `error` key is still successful data.
The offline script starts with an empty roster, creates investigation and verification
squads plus a nested research squad and worker-owned helpers, then reuses them on
later prompts. The command-line `mix ai.demo` follows the same native hierarchy.

The **Recursive quicksort** page (`/examples/quicksort`) demonstrates BEAM process
fan-out without an AI provider. Start the example and sort 4,096 shuffled integers:
every nonempty partition gets an Aikido agent, including singleton partitions.
Each node spawns its smaller/larger children after choosing a pivot; child readiness
and sorted results travel through typed signals. Reducers only compute partitions
and return directives. Native Ash notifications publish progress to LiveView.

The counters and depth histogram cover the entire tree. Select a node in the
six-level diagram or the bounded node list to inspect a subtree. Rendering limits
never limit agent creation. A child stops after its parent records the sorted result;
its recorded node remains available for inspection. Stopping the root releases any
remaining descendants and deletes their temporary snapshots. Start a new
example to sort another list. The form accepts up to 100,000 values, and the example
runtime permits 20,000 concurrent I/O tasks to accommodate large bursts of spawning
and progress notifications. This is a lifecycle demonstration, not a claim that
process-based quicksort outperforms `Enum.sort/1`.

Benchmark the actual recursive tree and its UI with `mix bench.quicksort`.
See [the benchmark guide](bench/README.md) for native EKV shard comparisons,
checkpoint/WAL measurements, process cleanup checks and performance limits.
The UI maintains counts incrementally and visits only visible branches. Display summaries live in the example app independently of the LiveView and
sorting processes, so reconnects retain recorded nodes and counts. This history
is in memory and does not survive an app restart. Child activation failures return
signals to the parent, which retains the partition and retries transient failures
up to eight times with exponential backoff capped at ten seconds. Readiness makes
pending retries obsolete; exhaustion marks the affected branch and its ancestors
failed. This does not guarantee recovery from sustained storage overload.

For the 100,000-agent stress test, use eight native EKV shards and a fresh directory:

```sh
AIKIDO_EXAMPLES_EKV_SHARDS=8 AIKIDO_DURABLE_DIR=_build/quicksort-eight-shards mix phx.server
```

Do not reuse a one-shard directory with eight shards: EKV fixes the physical
partitioning when the store is created. The normal one-shard configuration stays
compatible with existing example stores. Both configurations checkpoint agents;
this setting does not disable persistence. Browser progress renders at most ten
times per second, with terminal root events flushed immediately. Every node's
status is retained independently of that rendering rate.

The live research demo defaults to 40 model turns, three minutes per model call,
and one hour per tool call and top-level request. Transient model failures
get up to four retries with bounded backoff, still inside the shared run deadline.
Nested assignments inherit
the parent's remaining absolute deadline instead of receiving fresh budgets.
`agents.delegate` accepts `worker_lifecycle = "stop"` for one-off workers; omitted
or `"keep"` retains reusable teammates. Select a tree node for its activity/state.
Single-agent examples instead offer **View current agent state** in Under the hood,
using the existing subscribed, credential-free display projection.

Agents use periodic DurableServer checkpoints by default (30 seconds). Their start
action accepts `sync` policy overrides, inherited by children. Overlapping team
spawns queue behind the active topology operation rather than failing with an
operation-in-progress error. This keeps parallel Lua tool calls usable.

Team tool failures use native Ash AI and AshLua error protocols to explain how
to recover from invalid member names, duplicate spawns, limits and deadlines.
Lua error tables are normalized before JSON serialization, including scripts
that return `nil, err` instead of raising with `assert`. Unexpected internal
failures provide recovery guidance without returning raw exception data.

Team diagrams retain stopped members as grey nodes for the current run. Select
one to inspect its last recorded task, result and state. This is UI history;
retired processes and their subscriptions are still released. Starting a new run
creates a new tree.

### Telemetry dashboard

Open **Telemetry dashboard** in the sidebar, or visit `/dashboard`. This uses
Phoenix LiveDashboard with native Aikido, Ash and ReqLLM metrics:

- **Agents**: readiness/activation counts and recurring schedule events.
- **Signals**: processed and rejected signals, raised failures and reducer latency.
- **Directives**: dispatch counts, latency and raised failures. Dispatch timing
  excludes work that a directive starts in another task.
- **AI**: provider request latency, HTTP outcomes, transport retries, exceptions,
  input/output/reasoning tokens and cost estimates when reported. Offline scripts
  do not generate provider requests. Missing usage or prices stay absent.
- **Ash**: native command, reducer and tool action counts and durations.
- **BEAM**: memory and scheduler run queues from the standard telemetry poller.

Keep a metrics tab open while exercising an example in another tab. Charts collect
only events observed while their page is open; they are not persisted history or
current-agent counts. Native Processes and Applications pages show process and
supervision information. Agent state is still inspected through the example's
agent detail popup. No agent completion is polled to produce these charts.

The local dashboard does not enable request logging, environment-variable display
or destructive process controls. Metric tags contain operation/resource names,
not credentials, prompts, actor data or individual request IDs. The example server
binds to loopback; add your own access control before exposing it remotely.

The Delegated work sidebar aggregates tasks from the entire recorded team tree,
including retained stopped subteams. Each task identifies its dispatching team
and the full member path, so same-named researchers remain distinguishable.

The research-team example starts with only the orchestrator. Its model creates
workers and squads as needed; offline mode demonstrates the same dynamic startup.
Reloading retains the current run. Restart the example to begin with a fresh roster.

Research delegation uses one `agents.delegate` Lua action. It waits in the default
`foreground` mode; `mode = "background"` returns a task ID and delivers the result
later. Supplying an existing `task_id` with background mode releases its waiter
without cancelling its worker. Use **Continue in background** in Delegated work,
then queue a steering message while the orchestrator continues. The team rejects
circular foreground waits with an error describing the dependency chain.

The AI metrics read both synchronous ReqLLM token envelopes and streaming usage.
Empty token charts after successful requests indicate missing usage, while an
empty cost chart can mean model pricing is unavailable (including coding-plan
models). Exception charts count raised provider/transport exceptions, separately
from tool and reducer failures. Charts collect only while their metrics page is
open; reload that page after changing metric definitions.

Research teams use `options %{completion: :tasks}`: an interim model answer waits
for background assignments notifying that team, and their result messages resume
the same request and deadline. Delegation inherits the parent deadline; an
explicit shorter timeout can cap it. Fire-and-forget tasks and work requested by
other members do not hold the team's answer.

The research team and its squads allow 16,384 output tokens and ten minutes per
model/HTTP attempt, within the shared one-hour task deadline. Both model options
and execution limits propagate into dynamically created squads and researchers.
Every research squad starts empty; it creates workers for its assigned task.
Reasoning can consume the provider's output-token budget. A length-limited
response now fails with a typed truncation error and recovery guidance rather
than silently accepting a partial report. Provider summaries show finish reasons
alongside HTTP status and duration.

Conversations, streaming answers, delegated findings and agent details render
Markdown through MDEx. Tables use the playground theme and wide content scrolls
within its panel; raw HTML is escaped and generated HTML is sanitized. All these
views reuse the shared `AgentExamplesWeb.Markdown.markdown/1` component.

Each running example has a built-in **Aikido inspector** below its main panels.
It retains the last 100 observed transitions across the subscribed team tree.
Filter by agent ID or signal type, select an event, and switch between Diff,
Before, State, Signal and Directives. Expand values in Tree view or switch to
syntax-highlighted Raw JSON. Dense signal rows and independently scrolling panes
keep the inspector bounded; source definitions are highlighted as Elixir.
Selecting an event or interacting with its details pins that snapshot, including
expanded tree nodes. **Live** returns to following new signals. Rows include a
PID with a consistent hash-derived color; hover to see and copy its full agent ID.
Directive details include all
struct fields, subject to the same schema sensitivity and size limits as state.
Native `sensitive? true` metadata redacts resource attributes, mounted slice state,
nested resource values and routed signal/action arguments before history is
recorded. Untyped maps preserve their values; field names alone do not trigger
redaction. Applications own any additional display or export policy. Size
limits truncate individual branches while preserving the expandable structure.
Failed signals show the native error explanation, whether state changed, and
links to their input and before/after snapshots. This processing result is
separate from a process-exit notification; raw error details remain expandable.
History survives a page reload while the
preview process remains alive and resets for a new example run. Inspection is
read-only: it never replays network calls or rewinds running agents. Explicitly
sensitive schema fields are projected, executable values use display placeholders,
and oversized values are explicitly truncated. It records future events;
there is no reconstruction of events from before capture began.

### Playground scope during durable activation

The playground starts each browser run with its existing browser actor
(`%{id: browser_id}`) and the `"playground"` tenant. The same native Ash scope
is used for subsequent commands and inherited child activation. Anonymous examples
remain anonymous; the adapter does not create an actor for them.

`AgentExamples.DurableScope` uses the endpoint's existing Phoenix signing trust
to issue a credential bound to the resource, runtime instance, logical agent ID,
partition, durable supervisor and durable key. The token contains the browser ID
and tenant, not an actor struct, raw caller scope or provider API key. It restores
the same browser actor after a saved activation. Unsupported actor shapes,
application context, disabled authorization and transient tracers are rejected
rather than silently converted into another scope.

This is a local playground trust model, not an application authorization service.
Tokens expire after 30 days; changing the endpoint signing secret invalidates
existing tokens. Individual credential revocation is not implemented. Production
applications should authenticate their own execution credential and resolve current
permissions through their own configured durable scope adapter.

The `/examples/proxy` playground also offers weighted sticky sessions: two local
healthy targets have relative weights 1:3. It makes two requests with one browser
session identity and carries the first successful affinity into the second call.
All credentials and responses are synthetic; no provider account is required.
