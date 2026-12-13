# AI run deadlines

A caller supplies an absolute deadline once when it starts a run. The same
instant bounds active work and waiting without an in-flight attempt.

| Story | Behavior | Owning test |
| --- | --- | --- |
| [US-AIKIDO-DEADLINE-01](US-AIKIDO-DEADLINE-01-waiting-run.md) | Settle a waiting run at its seeded deadline | `test/aikido/ai_react/run_deadline_test.exs`: a waiting run expires without an in-flight attempt and publishes one terminal outcome |

Implementation: the run-deadline timer owns only the whole-run deadline. The
native member-task timer remains the assignment timeout owner; this story does
not add another native member-task timeout owner.

See [the architecture](../../../architecture/run-deadlines.md) for timer,
restore, hook, cancellation and delivery boundaries.
