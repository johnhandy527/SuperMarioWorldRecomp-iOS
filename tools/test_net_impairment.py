#!/usr/bin/env python3
"""Run real multi-process RNet LAN/UDP rollback regressions and preserve evidence.

The two-seat scenarios fork independent Host/Join processes. Each process
creates its own RNetSession, performs the LAN session handshake over UDP,
publishes distinct local input samples, and runs the rollback driver against
the other process. The driver grades every per-tick deterministic digest
against the peer timeline. The impairment simulator delays/jitters/reorders
real loopback datagrams. These are framework transport + deterministic-fixture
tests, not the iOS Network.framework TCP adapter or ROM-backed SMW gameplay.
"""
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build-net-tests"
SRC = ROOT / "snesrecomp/lib/recomp-net"
ARTIFACTS = ROOT / "artifacts/netplay"
EXE = ".exe" if os.name == "nt" else ""


def run(cmd, timeout, cwd=ROOT, log_name=None):
    rendered = [str(c) for c in cmd]
    print("+", " ".join(rendered), flush=True)
    if log_name:
        result = subprocess.run(rendered, cwd=cwd, check=True, timeout=timeout,
                                text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT)
        log = ARTIFACTS / log_name
        log.write_text(result.stdout, encoding="utf-8")
        print(result.stdout, end="" if result.stdout.endswith("\n") else "\n",
              flush=True)
        return result.stdout
    subprocess.run(rendered, cwd=cwd, check=True, timeout=timeout)
    return ""


def verify_two_process_evidence(scenario, console):
    """Require both process reports, confirmed progress, and actual resimulation."""
    reports = {}
    for line in console.splitlines():
        if scenario not in line or not re.search(r"\bseat[01]\b", line):
            continue
        seat = int(re.search(r"\bseat([01])\b", line).group(1))
        reports[seat] = line
    if set(reports) != {0, 1}:
        raise RuntimeError(f"{scenario}: missing independent seat reports: {reports}")
    for seat, line in reports.items():
        sim = re.search(r"\bsim=(\d+)", line)
        confirmed = re.search(r"\bconfirmed=(\d+)", line)
        resim = re.search(r"\bresim=(\d+)", line)
        if not sim or int(sim.group(1)) < 400:
            raise RuntimeError(f"{scenario}: seat {seat} did not complete the tick run: {line}")
        if not confirmed or int(confirmed.group(1)) == 0:
            raise RuntimeError(f"{scenario}: seat {seat} has no confirmed network progress: {line}")
        if not resim or int(resim.group(1)) == 0:
            raise RuntimeError(f"{scenario}: seat {seat} did not resimulate after late inputs: {line}")
    logs = sorted(ARTIFACTS.glob(f"rb_driver_test_{scenario}_*.log"))
    if len(logs) < 2 or any(p.stat().st_size == 0 for p in logs):
        raise RuntimeError(f"{scenario}: expected non-empty per-process logs, got {logs}")
    print(f"EVIDENCE {scenario}: two process reports, confirmed network progress, "
          f"rollback resimulation, and {len(logs)} process logs present", flush=True)


def main():
    if not (SRC / "CMakeLists.txt").exists():
        raise SystemExit("recomp-net submodule missing: "
                         "git -C snesrecomp submodule update --init lib/recomp-net")
    ARTIFACTS.mkdir(parents=True, exist_ok=True)
    for old in ARTIFACTS.glob("rb_driver_test_*.log"):
        old.unlink()
    for old in ARTIFACTS.glob("*.console.log"):
        old.unlink()

    run(["cmake", "-S", SRC, "-B", BUILD,
         "-DRNET_BUILD_EXAMPLES=OFF", "-DCMAKE_BUILD_TYPE=Release"], timeout=300)
    targets = ["rb_driver_test", "rollback_episode_test",
               "state_replay_test", "session_state_test"]
    run(["cmake", "--build", BUILD, "-j4", "--target", *targets], timeout=900)

    driver = BUILD / f"rb_driver_test{EXE}"
    # Each two-seat scenario forks two independent processes and opens real
    # RNet LAN UDP sessions. Latency+jitter force late/reordered input rows.
    two_seat_scenarios = [
        "inline-loopback",
        "mixed-rtt60",
        "incremental-rtt200",
        "drain-one-side-rtt200",
    ]
    for scenario in two_seat_scenarios:
        output = run([driver, scenario], timeout=600, cwd=ARTIFACTS,
                     log_name=f"{scenario}.console.log")
        verify_two_process_evidence(scenario, output)

    # Multi-seat packet-loss and pause/resume paths exercise recovery under
    # datagram loss and held-session continuation.
    for scenario in ["4seat-loss2", "hold-rtt60"]:
        run([driver, scenario], timeout=600, cwd=ARTIFACTS,
            log_name=f"{scenario}.console.log")

    for name in targets[1:]:
        run([BUILD / f"{name}{EXE}"], timeout=600,
            log_name=f"{name}.console.log")

    summary = (
        "PASS: independent-process RNet Host/Join session establishment; "
        "bidirectional UDP input exchange; delayed/jittered/reordered datagrams; "
        "rollback resimulation; peer per-tick deterministic timeline equality; "
        "captured console and per-process logs. Framework deterministic fixture "
        "only; not ROM-backed SMW or iOS Network.framework validation.\n"
    )
    (ARTIFACTS / "VALIDATION_SUMMARY.txt").write_text(summary, encoding="utf-8")
    print(summary, end="", flush=True)


if __name__ == "__main__":
    main()
