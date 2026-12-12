# AI run deadlines

A caller supplies an absolute deadline once when it starts a run. The same
instant bounds active work and waiting without an in-flight attempt.

| Story | Behavior | Owning test |
| --- | --- | --- |
| [US-AIKIDO-DEADLINE-01](US-AIKIDO-DEADLINE-01-waiting-run.md) | Settle a waiting run at its seeded deadline | `test/aikido/ai_react/run_deadline_test.exs`: a waiting run expires without an in-flight attempt and publishes one terminal outcome |

Implementation: Makewright Task `01a26b27-4506-7237-b7db-ffaf6b802b7f` / bead
`lmcp-kcg` — generic Aikido run-deadline timer. The Makewright caller-seeding task
and its existing stories remain separate. This SDK story does not add another
native member-task timeout owner.

See [the architecture](../../../architecture/run-deadlines.md) for timer,
restore, hook, cancellation and delivery boundaries.
