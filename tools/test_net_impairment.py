#!/usr/bin/env python3
"""Exercise rollback netplay under injected link impairments.

Builds recomp-net's own forked two-process driver test plus the episode,
state-replay (hard resync), and multi-seat state-transfer fault tests, then
runs the scenarios that inject each condition:

- latency + jitter: rb_driver_test incremental-rtt200 (100 ms one-way per
  peer, +/-25 ms jitter, forced mispredicts) and mixed-rtt60; the receive-
  side simulator (RNET_SIM_*) delays and reorders real UDP loopback
  datagrams, so both peers roll back around late inputs.
- packet loss: 4seat-loss2 (2% of arriving datagrams dropped per seat).
- pause/resume (reconnection-adjacent): hold-* scenarios stop every seat
  mid-match, hold a second, and resume in the same epoch; drain-one-side
  propagates a stop to a peer that was never asked.
- seat vanish + state resync: session_state_test drops/reorders STATE_
  datagrams, loses chunks/acks, and vanishes a seat until the host drops
  it from a transfer; state_replay_test covers hard_resync epoch reset.

These are the framework (snesrecomp/lib/recomp-net) harnesses, not
SMW-specific ones; the toy engine in rb_driver_test grades per-tick
digests across processes the way a real engine harness would.
"""
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build-net-tests'
SRC = ROOT / 'snesrecomp/lib/recomp-net'
EXE = '.exe' if os.name == 'nt' else ''


def run(cmd, timeout):
    print('+', ' '.join(str(c) for c in cmd), flush=True)
    subprocess.run([str(c) for c in cmd], cwd=ROOT, check=True, timeout=timeout)


def main():
    if not (SRC / 'CMakeLists.txt').exists():
        raise SystemExit('recomp-net submodule missing: '
                         'git -C snesrecomp submodule update --init lib/recomp-net')
    run(['cmake', '-S', SRC, '-B', BUILD,
         '-DRNET_BUILD_EXAMPLES=OFF', '-DCMAKE_BUILD_TYPE=Release'], timeout=300)
    targets = ['rb_driver_test', 'rollback_episode_test',
               'state_replay_test', 'session_state_test']
    run(['cmake', '--build', BUILD, '-j4', '--target', *targets], timeout=900)

    driver = BUILD / f'rb_driver_test{EXE}'
    for scenario in ['incremental-rtt200', 'mixed-rtt60', '4seat-loss2',
                     'hold', 'drain-one-side-rtt200']:
        run([driver, scenario], timeout=600)
    for name in targets[1:]:
        run([BUILD / f'{name}{EXE}'], timeout=600)
    print('net impairment: latency/jitter, packet loss, hold/resume and '
          'seat-vanish state resync scenarios passed')


if __name__ == '__main__':
    main()
