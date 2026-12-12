# US-AIKIDO-DEADLINE-01 — Settle a bounded waiting run

As an SDK caller, I need a run that waits for required work to settle at its
original absolute deadline even when no model or tool attempt remains active.

## Scenario

```gherkin
Given a run starts with metadata.aikido_deadline_at
And a proposed answer waits for required todo evidence with no attempt in flight
When the absolute deadline passes
Then the run fails with RunDeadlineExceeded and the same deadline
And the caller receives one terminal outcome for that request
And later timer signals cannot replace that outcome
```

Owning test: `test/aikido/ai_react/run_deadline_test.exs`, “a waiting run expires
without an in-flight attempt and publishes one terminal outcome”.

Task: Makewright `01a26b27-4506-7237-b7db-ffaf6b802b7f` / `lmcp-kcg` — generic
Aikido run-deadline timer. Supplementary lifecycle regressions in that test file
cover cancellation, timeout competition, no allowance, stale correlation and
interrupted restore. Native assignment timing remains a separate contract.
