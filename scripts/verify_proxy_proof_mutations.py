#!/usr/bin/env python3
"""Check that production proxy laws reject unsafe production source mutations.

Run in an idle checkout. Originals are restored byte-for-byte, including when a
verification fails. Logs distinguish a named proof failure from missing tooling.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
LOGS = ROOT / "tmp" / "proxy-proof-mutations"
ROUTING = Path("lib/aikido/ai/proxy/routing.ex")
FAILURE = Path("lib/aikido/ai/proxy/failure.ex")
WEIGHTED = Path("lib/aikido/ai/proxy/weighted.ex")
AFFINITY = Path("lib/aikido/ai/proxy/affinity.ex")
CHECKPOINT = Path("lib/aikido/ai_react/checkpoint.ex")
COMMAND = ["mix", "test", "test/aikido/ai/proxy/laws", "--only", "laws", "--max-cases", "1"]


def replace_once(source, old, new):
    if source.count(old) != 1:
        raise RuntimeError(f"Expected exactly one mutation site: {old!r}")
    return source.replace(old, new, 1)


MUTATIONS = [
    ("sticky_retention_drop", AFFINITY,
     [("if Atom.to_string(target.id) == id,", "if false,")],
     "eligible_binding_is_retained"),
    ("sticky_key_mismatch", AFFINITY,
     [("def retained(targets, %__MODULE__{key: key, target_id: id}, key) do",
       "def retained(targets, %__MODULE__{target_id: id}, _key) do")],
     "a_changed_key_cannot_retain_an_old_binding"),
    ("sticky_adoption_drop", AFFINITY,
     [("do: Map.put(state, :proxy_affinity, affinity)", "do: state")],
     "successful_fallback_replaces_the_prior_binding"),
    ("sticky_restore_drop", CHECKPOINT,
     [("Map.merge(%{pending_tool_calls: [], tool_results_received: []})",
       "Map.merge(%{pending_tool_calls: [], tool_results_received: [], proxy_affinity: nil})")],
     "interrupted_restore_keeps_the_successful_target"),
    ("weighted_boundary", WEIGHTED,
     [("ticket < weight,", "ticket <= weight,")],
     "consuming_an_interval_preserves_the_remaining_ticket"),
    ("wrong_order", ROUTING,
     [("do: {:ok, id}, else: select(rest, now)", "do: select(rest, now), else: select(rest, now)")],
     "selection_is_first_eligible"),
    ("budget_replenishment", ROUTING,
     [("do: {:ok, remaining - 1}", "do: {:ok, remaining + 1}")],
     "reservation_consumes_one"),
    ("forbidden_replay", FAILURE,
     [("def replay?(_), do: false", "def replay?(_), do: true")],
     "only_rejected_capacity_replays"),
    ("post_commit_fallback", ROUTING,
     [("def reserve(_remaining, true, _terminal, _deadline, _now), do: {:error, :committed}",
       "def reserve(remaining, true, _terminal, _deadline, _now), do: {:ok, remaining - 1}"),
      ("state.committed? -> finish(state, :partial_output)", "false -> finish(state, :partial_output)")],
     "commitment_blocks_reservation"),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", nargs="+", choices=[item[0] for item in MUTATIONS])
    selected = parser.parse_args().only
    LOGS.mkdir(parents=True, exist_ok=True)
    originals = {path: (ROOT / path).read_bytes() for path in [ROUTING, FAILURE, WEIGHTED, AFFINITY, CHECKPOINT]}
    records = []
    environment = dict(os.environ, MIX_ENV="test", LYNX_CACHE="0")
    try:
        for name, path, replacements, expected in MUTATIONS:
            if selected and name not in selected:
                continue
            source = originals[path].decode()
            for old, new in replacements:
                source = replace_once(source, old, new)
            (ROOT / path).write_text(source)
            command = list(COMMAND)
            if name.startswith("sticky_"):
                command[2] = "test/aikido/ai/proxy/laws/affinity_test.exs"
            result = subprocess.run(command, cwd=ROOT, env=environment,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            (LOGS / f"{name}.log").write_text(result.stdout)
            detected = result.returncode != 0 and f"proof for law {expected}" in result.stdout
            records.append({"mutation": name, "detected": detected,
                            "expected_law": expected, "exit_code": result.returncode, "command": command})
            (ROOT / path).write_bytes(originals[path])
            print(f"{name}: {'detected' if detected else 'FAILED'}", flush=True)
            if not detected:
                raise RuntimeError(f"No named proof failure; inspect {LOGS / (name + '.log')}")
    finally:
        for path, content in originals.items():
            (ROOT / path).write_bytes(content)
        (LOGS / "results.json").write_text(json.dumps({
            "command": COMMAND, "source_sha256": {
                str(path): hashlib.sha256(content).hexdigest() for path, content in originals.items()
            }, "mutations": records}, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
