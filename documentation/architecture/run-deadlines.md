# Absolute AI run deadlines

A caller can seed `metadata.aikido_deadline_at` when it starts a run. The value
is an absolute Unix-millisecond instant. Aikido retains that exact value for the
run. A nil value leaves the run unbounded. Attempt timeouts remain independent.

## Start and timer chain

`Aikido.AI.ask/3` → `Aikido.AgentServer.call/4` → the native slice action
[`Aikido.AiReact.Actions.Ask.run/3`][ask-implementation] → `Aikido.AiReact.RunState.begin_run/2`.
The run adopts the request ID and caller instant. Only a new run with an integer
deadline returns `Aikido.AiReact.Directives.CheckRunDeadline` beside tool setup.
`Aikido.AiReact.HookQueue.queue_event_hooks/3` releases the deadline directive
before lifecycle-hook gates. A synchronous `run_started` hook cannot defer it.
A new run opened by [`Aikido.AiReact.Actions.Deliver.run/3`][deliver-implementation] uses the same path.
A waiting run resumed by delivery retains its original timer and instant.

`CheckRunDeadline.exec/3` reads time at the effect boundary. It uses the trusted
transient `aikido_attempt_timing` scope capability when supplied, or
[`Aikido.Durable.timing/1`][runtime-clock] for the runtime clock. It performs no state read or
state write. If the instant is still future, it calls
`Aikido.AiReact.AttemptTiming.schedule_at/4`. The production backend calls
`Process.send_after/3`. The scheduled `ai.react.deadline` signal contains the
request ID and original instant, with no expiry observation yet.

The internal route calls [`Aikido.AiReact.Actions.Deadline.run/3`][deadline-implementation]. It rejects a
stale request, a different instant, a terminal run, or a run already settling a
terminal hook. Otherwise it returns `CheckRunDeadline` again. The directive
reads wall time again. If the timer fired early, it schedules the remaining
delay against the same instant. It cannot grant a new allowance.

If the instant has passed, `CheckRunDeadline.exec/3` calls
[`Aikido.Directives.Emit.exec/3`][emit-implementation] with an observed expiry. The same internal action
correlates it again and adopts `:failed` with
`Aikido.AiReact.Errors.RunDeadlineExceeded{deadline_at, status}`. The error
records the active status before expiry. All reducer decisions remain pure;
clock observations and timer delivery remain effects.

## Settlement and competing attempts

`Deadline.run/3` → `Aikido.AiReact.RunState.resolve_run_outcome/3` →
`Aikido.AiReact.HookQueue.queue_event_hooks_if_changed/4`. Existing cleanup
clears transient tools, streams and handoff data. The `:run_failed` hook retains
its existing synchronous settlement contract. A pending terminal hook prevents
another expiry from replacing the outcome or queuing that hook twice.

`Aikido.AiReact.CancellableTask.run_cancellable_attempts/5` uses
`Aikido.AgentServer.subscribe/4` and then `Aikido.AgentServer.state/3` to observe
its owner. A terminal transition cancels its supervised work and runs its
registered cleanup. Model streaming cleanup therefore closes the stream as it
does on explicit cancellation. Public terminal subscriptions observe the final
failed state after synchronous terminal hooks finish.

The whole-run timer competes with the existing attempt timer at the inherited
instant. If run expiry settles first, its cause is `RunDeadlineExceeded`. If the
model attempt settles first, its `ModelTimeout{kind: :deadline}` remains the
cause projected through `ProviderRequestFailed`. Tool/preparation attempt
failures retain their existing contract. A later timer cannot relabel a settled
cause. Tests select both real timer orderings through the existing manual clock;
the production-clock test also exercises native delayed delivery.

Old timer messages are not cancelled. Correlation makes their eventual delivery
harmless. Process exit removes process-local timers. No timer reference enters
persistent state. There is no public mid-run binding API.

## Restore

[`Aikido.AiReact.Slice.externalize/1`][checkpoint-externalize] →
`Aikido.AiReact.Checkpoint.externalize/1` retains diagnostic `deadline_at` while
removing transient data. Saved-state [`Aikido.AiReact.Slice.reinstate/1`][checkpoint-reinstate] →
`Aikido.AiReact.Checkpoint.reinstate/3` keeps the existing interruption rule:
`:setup`, `:running` and `:waiting` become `:failed` with `:interrupted`.
Restoration returns no timer directive and replays no work. A late old expiry
cannot replace `:interrupted`. A live process reattachment keeps that process's
existing timer. This mechanism makes no claim about an application's release
restart policy or a population of old nil-deadline runs.

## Team delivery boundary

The native member-task timer remains the assignment timeout owner. This change
adds no member metadata, workflow timer, reaper or application dependency pin.

`Aikido.Team.TaskDelivery.task_result_delivery_directives/3` →
`Aikido.Team.TaskDelivery.conversation_message_for_task_result/1` →
`Aikido.Team.Delivery.directive/5` has two existing paths:

- With an authenticated execution scope, [`Aikido.Team.Directives.Deliver.exec/3`][team-delivery-implementation]
  calls `Aikido.Signal.Delivery.send/5`. Receiver admission calls
  `Aikido.Team.Delivery.permitted?/4`. A result captured for an active receiving
  run requires that same run to remain active. A failed receiver rejects it.
- Without that scope, delivery uses [`Aikido.Directives.Emit.exec/3`][emit-implementation].
  [`Aikido.AiReact.Actions.Deliver.run/3`][deliver-implementation] can open a new run on an idle or failed
  receiver. Terminal task metadata omits the top-level deadline. A new run can
  therefore be unbounded until application teardown. This is the D1 acceptance
  risk; the generic idle-delivery contract remains unchanged.

The tests cover the post-deadline task-timeout ordering in both paths and join
model and member processes after stop. Their existence is not an execution
receipt. Application incident closure requires their executed results and the
application's actual identity and teardown path.

[ask-implementation]: https://github.com/barnabasJ/aikido/blob/f4259333a3ab1ae952127e209f437be579e2cdab/lib/aikido/ai_react/actions/ask.ex#L7
[deliver-implementation]: https://github.com/barnabasJ/aikido/blob/f4259333a3ab1ae952127e209f437be579e2cdab/lib/aikido/ai_react/actions/deliver.ex#L18
[runtime-clock]: https://github.com/barnabasJ/aikido/blob/f4259333a3ab1ae952127e209f437be579e2cdab/lib/aikido/durable.ex#L368
[deadline-implementation]: https://github.com/barnabasJ/aikido/blob/f4259333a3ab1ae952127e209f437be579e2cdab/lib/aikido/ai_react/actions/deadline.ex#L11
[emit-implementation]: https://github.com/barnabasJ/aikido/blob/f4259333a3ab1ae952127e209f437be579e2cdab/lib/aikido/directives/emit.ex#L29
[checkpoint-externalize]: https://github.com/barnabasJ/aikido/blob/f4259333a3ab1ae952127e209f437be579e2cdab/lib/aikido/ai_react/slice.ex#L520
[checkpoint-reinstate]: https://github.com/barnabasJ/aikido/blob/f4259333a3ab1ae952127e209f437be579e2cdab/lib/aikido/ai_react/slice.ex#L537
[team-delivery-implementation]: https://github.com/barnabasJ/aikido/blob/f4259333a3ab1ae952127e209f437be579e2cdab/lib/aikido/team/directives/deliver.ex#L54
