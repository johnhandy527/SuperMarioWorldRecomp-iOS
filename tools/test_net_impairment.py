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
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build-net-impairment"
SRC = ROOT / "snesrecomp/lib/recomp-net"
ARTIFACTS = ROOT / "artifacts/netplay"
HARNESS = ROOT / "test/netplay"
EXE = ".exe" if os.name == "nt" else ""


def run(cmd, timeout, cwd=ROOT, log_name=None):
    rendered = [str(c) for c in cmd]
    print("+", " ".join(rendered), flush=True)
    if log_name:
        log = ARTIFACTS / log_name
        with log.open("w", encoding="utf-8") as stream:
            result = subprocess.run(rendered, cwd=cwd, timeout=timeout,
                                    stdout=stream, stderr=subprocess.STDOUT)
        output = log.read_text(encoding="utf-8")
        print(output, end="" if output.endswith("\n") else "\n", flush=True)
        result.check_returncode()
        return output
    subprocess.run(rendered, cwd=cwd, check=True, timeout=timeout)
    return ""


REPORT = re.compile(r"(?P<scenario>\S+)\s+seat(?P<seat>\d+)\s+(?P<metrics>init=.*)")
TIMELINE = re.compile(r"(\S+) timeline seat0 seat1 confirmed_through=(\d+)")


def verify_two_process_evidence(scenario, console):
    """Check that exactly the two requested peers replayed and agree."""
    reports = {}
    timelines = []
    for line in console.splitlines():
        if report := REPORT.fullmatch(line):
            name, seat, metrics = report.groups()
            if name != scenario or seat not in {"0", "1"} or seat in reports:
                raise RuntimeError(f"{scenario}: unexpected peer report: {line}")
            reports[seat] = dict(re.findall(r"(\w+)=(\d+)", metrics))
        if timeline := TIMELINE.fullmatch(line):
            name, tick = timeline.groups()
            if name != scenario:
                raise RuntimeError(f"{scenario}: unexpected timeline report: {line}")
            timelines.append(int(tick))

    if set(reports) != {"0", "1"}:
        raise RuntimeError(f"{scenario}: missing Host or Join report: {reports}")
    for seat, metrics in reports.items():
        sim = int(metrics.get("sim", 0))
        confirmed = int(metrics.get("confirmed", 0))
        resim = int(metrics.get("resim", 0))
        if sim < 400 or not 0 < confirmed <= sim or resim == 0:
            raise RuntimeError(f"{scenario}: invalid progress/resimulation for seat {seat}: {metrics}")

    common = min(int(metrics["confirmed"]) for metrics in reports.values())
    if timelines != [common]:
        raise RuntimeError(f"{scenario}: expected one matching timeline through tick "
                           f"{common}, got {timelines}")

    for role in ("initiator", "follower"):
        log = ARTIFACTS / f"rb_driver_test_{scenario}_{role}.log"
        if not log.is_file() or log.stat().st_size == 0:
            raise RuntimeError(f"{scenario}: missing or empty process log: {log}")
    print(f"EVIDENCE {scenario}: timeline matches through confirmed tick {common}; "
          f"Host confirmed={reports['0']['confirmed']} resim={reports['0']['resim']}; "
          f"Join confirmed={reports['1']['confirmed']} resim={reports['1']['resim']}; "
          "both process logs present", flush=True)


def main():
    if not (SRC / "CMakeLists.txt").exists():
        raise SystemExit("recomp-net submodule missing: "
                         "git -C snesrecomp submodule update --init lib/recomp-net")
    ARTIFACTS.mkdir(parents=True, exist_ok=True)
    for old in ARTIFACTS.glob("rb_driver_test_*.log"):
        old.unlink()
    for old in ARTIFACTS.glob("*.console.log"):
        old.unlink()
    (ARTIFACTS / "VALIDATION_SUMMARY.txt").unlink(missing_ok=True)

    BUILD.mkdir(parents=True, exist_ok=True)
    # Apply the test-only changes to a build-local copy of the pinned driver.
    shutil.copyfile(SRC / "tests/rb_driver_test.c", BUILD / "rb_driver_test.c")
    run(["patch", "--batch", "--forward", "--fuzz=0", "-p1",
         "-i", HARNESS / "rb_driver_evidence.patch"], cwd=BUILD, timeout=10)

    run(["cmake", "-S", HARNESS, "-B", BUILD,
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
