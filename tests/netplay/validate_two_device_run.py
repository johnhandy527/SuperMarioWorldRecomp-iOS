#!/usr/bin/env python3
"""Validate paired SMW Recomp netplay telemetry JSONL logs.

This is a trace validator, not a network simulator or emulator. The game/host
must emit the documented events; this tool checks two peers' evidence.
"""
from __future__ import annotations

import argparse
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path


REQUIRED_START_FIELDS = {
    "type", "session_id", "peer_id", "local_player", "remote_player",
    "protocol_version", "initial_digest", "build_id",
}


def load_trace(path: Path):
    events = []
    for line_no, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        try:
            event = json.loads(line)
        except json.JSONDecodeError as exc:
            raise ValueError(f"{path}:{line_no}: invalid JSON: {exc}") from exc
        if not isinstance(event, dict) or not isinstance(event.get("type"), str):
            raise ValueError(f"{path}:{line_no}: each event needs a string 'type'")
        event["_line"] = line_no
        events.append(event)
    if not events:
        raise ValueError(f"{path}: trace is empty")
    return events


def one(events, kind):
    matches = [e for e in events if e["type"] == kind]
    return matches[0] if matches else None


def failures_for_pair(a, b, names):
    failures = []
    starts = [one(a, "session_started"), one(b, "session_started")]
    for name, start in zip(names, starts):
        if start is None:
            failures.append(f"{name}: missing session_started")
            continue
        missing = REQUIRED_START_FIELDS - start.keys()
        if missing:
            failures.append(f"{name}: session_started missing {sorted(missing)}")
    if any(s is None for s in starts):
        return failures

    sa, sb = starts
    for field in ("session_id", "protocol_version", "initial_digest", "build_id"):
        if sa.get(field) != sb.get(field):
            failures.append(f"peers disagree on {field}: {sa.get(field)!r} != {sb.get(field)!r}")
    if sa.get("peer_id") == sb.get("peer_id"):
        failures.append("peer_id must be unique on the two devices")
    if sa.get("local_player") != sb.get("remote_player") or sb.get("local_player") != sa.get("remote_player"):
        failures.append("player ownership is not complementary between peers")
    if {sa.get("local_player"), sa.get("remote_player")} != {1, 2}:
        failures.append("session must assign exactly logical players 1 and 2")

    # Digest checkpoints are compared only at confirmed frames. Predicted
    # frames may legitimately differ before late inputs have been reconciled.
    def confirmed_digests(events):
        out = {}
        for e in events:
            if e["type"] == "state_digest" and e.get("confirmed") is True:
                frame, digest = e.get("frame"), e.get("digest")
                if not isinstance(frame, int) or not isinstance(digest, str) or not digest:
                    failures.append(f"invalid confirmed state_digest at line {e['_line']}")
                    continue
                if frame in out and out[frame] != digest:
                    failures.append(f"one peer reported conflicting digests at confirmed frame {frame}")
                out[frame] = digest
        return out

    da, db = confirmed_digests(a), confirmed_digests(b)
    common = sorted(da.keys() & db.keys())
    if not common:
        failures.append("no shared confirmed-frame digest checkpoints")
    for frame in common:
        if da[frame] != db[frame]:
            failures.append(f"state digest mismatch at confirmed frame {frame}: {da[frame]} != {db[frame]}")

    for name, events in zip(names, (a, b)):
        counts = Counter(e["type"] for e in events)
        for kind in ("input_sampled", "state_digest"):
            if counts[kind] == 0:
                failures.append(f"{name}: missing {kind} telemetry")
        for e in events:
            if e["type"] == "rollback":
                if not isinstance(e.get("from_frame"), int) or not isinstance(e.get("to_frame"), int):
                    failures.append(f"{name}: rollback at line {e['_line']} needs from_frame/to_frame")
                elif e["to_frame"] > e["from_frame"]:
                    failures.append(f"{name}: rollback target is after rollback origin at line {e['_line']}")
            if e["type"] == "resimulation_complete":
                if not isinstance(e.get("from_frame"), int) or not isinstance(e.get("through_frame"), int):
                    failures.append(f"{name}: resimulation_complete at line {e['_line']} needs frame range")
                elif e["through_frame"] < e["from_frame"]:
                    failures.append(f"{name}: invalid resimulation range at line {e['_line']}")
    return failures, common


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device_a", type=Path)
    parser.add_argument("device_b", type=Path)
    parser.add_argument("--require-rollback", action="store_true",
                        help="fail unless both traces include rollback and resimulation events")
    parser.add_argument("--require-reconnect", action="store_true",
                        help="fail unless at least one peer records disconnect and reconnect")
    args = parser.parse_args()

    try:
        a, b = load_trace(args.device_a), load_trace(args.device_b)
    except (OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    result = failures_for_pair(a, b, (str(args.device_a), str(args.device_b)))
    if isinstance(result, tuple):
        failures, common = result
    else:
        failures, common = result, []

    if args.require_rollback:
        for name, events in ((args.device_a, a), (args.device_b, b)):
            kinds = {e["type"] for e in events}
            if "rollback" not in kinds or "resimulation_complete" not in kinds:
                failures.append(f"{name}: required rollback/resimulation evidence missing")
    if args.require_reconnect:
        kinds = {e["type"] for e in a + b}
        if not {"disconnect", "reconnect"}.issubset(kinds):
            failures.append("required disconnect/reconnect evidence missing")

    print(f"Shared confirmed digest checkpoints: {len(common)}")
    print(f"Device A events: {len(a)}; Device B events: {len(b)}")
    if failures:
        print("FAIL")
        for failure in failures:
            print(f" - {failure}")
        return 1
    print("PASS: paired traces satisfy the checks in this validator")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
