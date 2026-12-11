# Dependency security reconciliation — 2026-12-11

This update addresses the Ash authorization advisory in the library and demo.
It also reconciles compatible security updates reported by Hex in those locks.
It does not change Aikido routing, authentication, stream, tracing or diagnostic
contracts. ReqLLM remains pinned to
`78ee402f5e3d4c86fdd16f5d1d5ee6c29e7c0848`.

## Dependency scope

- Require Ash `>= 3.40.1` within the existing major-version range; both locks
  select 3.40.1. See [GHSA-xv53-f8w2-j667](https://github.com/ash-project/ash/security/advisories/GHSA-xv53-f8w2-j667).
- Require optional LiveView `>= 1.2.16` within the existing major-version range,
  and demo Phoenix `>= 1.8.18` and Bandit `>= 1.15.0`. The locks select these
  patched releases.
- Library JSV 0.28.3 natively permits IDNA 8.0.0; this avoids an override and
  matches the demo's existing JSV/IDNA versions.
- Both locks select YAML Elixir 2.13.0. Demo-only updates include AshSql 0.9.2,
  DBConnection 2.10.3, Bandit 1.15.0, Ecto 3.14.3, MDEx 0.15.1 and its
  required native dependency 0.3.7.
  The MDEx direct requirement deliberately moves from `~> 0.14.1` to
  `~> 0.15.0` to admit the patched rendering release.
- Unrelated dependency locks are retained. The final lock delta and audit
  outputs are part of the release receipt.

Ash 3.40.1 rejects explicitly nil required action arguments. Omitting an input
still invokes its native default. Existing tests now check native required-argument
errors for explicit nil initialization IDs, generated start fields and signal
arguments. Rejected signals do not update state. No custom normalization or
validation bridge is introduced. The scheduler integration fixture supplies its
intended empty tick payload explicitly instead of relying on a nil action input
being replaced by a default.

## Remaining advisory qualification

Hex still reports Cloak 1.1.4 for CVE-2026-95105. The published advisory has no
fixed release and concerns the unauthenticated AES-CTR cipher. The demo's existing
`AgentExamples.Settings.Vault.init/1` configures only `Cloak.Ciphers.AES.GCM`,
with tag `AES.GCM.V1`. This update does not change that cipher, key handling or
stored data. No package-wide clean-audit claim is made. See the
[EEF advisory record](https://osv.dev/vulnerability/EEF-CVE-2026-95105).

## Verification

The local baseline is Elixir 1.19.5 / OTP 28.5.0.4. Separate test and development
build directories avoid replacing BEAM files during coverage/proof translation.

| Check | Command | Result |
| --- | --- | --- |
| Native action and scheduler regressions | `mix test test/aikido/agent/agent_test.exs test/aikido/ash/agent_test.exs test/aikido/integration/scheduler_integration_test.exs --max-cases 1 --seed 677895` | 53 tests, zero failures |
| Full coverage and uncached production laws | `LYNX_CACHE=0 mix test --cover --max-cases 1 --seed 677895` | 14 law groups, 3 properties, 1,576 tests, zero failures; 88.4% coverage |
| Quality | `MIX_ENV=dev mix q` | Passed; Credo/Argus zero findings; Dialyzer zero errors, zero skips |
| Final test-format/style check | `mix format --check-formatted` and `mix credo --min-priority high` | Passed |
| Documentation | `mix docs --warnings-as-errors --no-open` | Passed |
| Demo | `mix test` in `examples/agent_app` | 182 tests, zero failures |
| Library advisory audit | `mix hex.audit` | Exit 0, no retired/security advisory packages |
| Demo advisory audit | `mix hex.audit` in `examples/agent_app` | Exit 1, only the qualified Cloak AES-CTR advisory above |

The successful full run used `MIX_ENV=test`,
`MIX_BUILD_PATH=_build/qa-security-test`, `ERL_FLAGS='+S 4:4'`,
`ELAN_HOME=/tmp/aikido-elan`, and the pinned Lean toolchain on `PATH`.
Development quality/docs used the separate `_build/qa-1.19` directory.
The first attempt overlapped test/dev artifacts and is not release evidence.
An isolated run then exposed the nil-input scheduler fixture and a dependent
counter expectation; both are corrected and covered by the final full passing
suite as well as the focused suite above.
No vulnerability reproduction, live provider call or credential read is part of
these checks. GitHub publication identity and remote CI are separate receipts.
