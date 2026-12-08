#!/usr/bin/env python3
"""Deterministic, bidirectional UDP impairment proxy for netplay tests.

Each peer sends to its own proxy listen endpoint. The proxy forwards datagrams
from side A to the configured peer B endpoint and vice versa. All impairment
decisions are seeded and reproducible for a fixed packet sequence.
"""
from __future__ import annotations

import argparse
import heapq
import json
import random
import select
import signal
import socket
import sys
import time
from dataclasses import dataclass
from typing import Optional


@dataclass(frozen=True)
class Side:
    listen: tuple[str, int]
    target: tuple[str, int]


def parse_endpoint(value: str) -> tuple[str, int]:
    if value.startswith("["):
        host, sep, port = value[1:].partition("]:")
        if not sep:
            raise argparse.ArgumentTypeError(f"invalid endpoint: {value}")
    else:
        host, sep, port = value.rpartition(":")
        if not sep:
            raise argparse.ArgumentTypeError(f"invalid endpoint: {value}")
    try:
        number = int(port)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"invalid port in endpoint: {value}") from exc
    if not host or not 1 <= number <= 65535:
        raise argparse.ArgumentTypeError(f"invalid endpoint: {value}")
    return host, number


class UdpImpairmentProxy:
    """Two-legged UDP forwarder with deterministic per-direction impairments."""

    def __init__(
        self,
        side_a: Side,
        side_b: Side,
        *,
        delay_ms: float = 0.0,
        jitter_ms: float = 0.0,
        loss: float = 0.0,
        burst_loss: int = 0,
        burst_probability: float = 0.0,
        reorder: float = 0.0,
        duplicate: float = 0.0,
        seed: int = 1,
    ) -> None:
        for name, value in (("loss", loss), ("burst_probability", burst_probability),
                            ("reorder", reorder), ("duplicate", duplicate)):
            if not 0.0 <= value <= 1.0:
                raise ValueError(f"{name} must be between 0 and 1")
        if delay_ms < 0 or jitter_ms < 0 or burst_loss < 0:
            raise ValueError("delay, jitter, and burst length must be non-negative")
        self.sides = (side_a, side_b)
        self.delay_ms = delay_ms
        self.jitter_ms = jitter_ms
        self.loss = loss
        self.burst_loss = burst_loss
        self.burst_probability = burst_probability
        self.reorder = reorder
        self.duplicate = duplicate
        self.random = random.Random(seed)
        self.seed = seed
        self.sockets: list[socket.socket] = []
        self.pending: list[tuple[float, int, int, bytes]] = []
        self.sequence = 0
        self.running = False
        self.burst_remaining = [0, 0]
        self.stats = {
            "received": [0, 0], "forwarded": [0, 0], "dropped_random": [0, 0],
            "dropped_burst": [0, 0], "duplicated": [0, 0], "send_errors": [0, 0],
        }

    def start(self) -> None:
        if self.sockets:
            return
        for side in self.sides:
            family = socket.AF_INET6 if ":" in side.listen[0] else socket.AF_INET
            sock = socket.socket(family, socket.SOCK_DGRAM)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.bind(side.listen)
            sock.setblocking(False)
            self.sockets.append(sock)
        self.running = True

    def close(self) -> None:
        self.running = False
        for sock in self.sockets:
            sock.close()
        self.sockets.clear()

    def _drop(self, direction: int) -> bool:
        if self.burst_remaining[direction] > 0:
            self.burst_remaining[direction] -= 1
            self.stats["dropped_burst"][direction] += 1
            return True
        if self.burst_loss and self.random.random() < self.burst_probability:
            self.burst_remaining[direction] = self.burst_loss - 1
            self.stats["dropped_burst"][direction] += 1
            return True
        if self.random.random() < self.loss:
            self.stats["dropped_random"][direction] += 1
            return True
        return False

    def _schedule(self, direction: int, payload: bytes) -> None:
        base = self.delay_ms
        jitter = self.random.uniform(-self.jitter_ms, self.jitter_ms) if self.jitter_ms else 0.0
        extra = self.random.uniform(0.0, self.jitter_ms * 2.0) if self.reorder and self.random.random() < self.reorder else 0.0
        delay = max(0.0, base + jitter + extra) / 1000.0
        copies = 2 if self.random.random() < self.duplicate else 1
        for copy_index in range(copies):
            self.sequence += 1
            # A tiny seeded skew prevents duplicate packets from being enqueued
            # at precisely the same instant while preserving their order.
            skew = copy_index * 0.000001
            heapq.heappush(self.pending, (time.monotonic() + delay + skew,
                                         self.sequence, direction, payload))
        if copies == 2:
            self.stats["duplicated"][direction] += 1

    def _flush_due(self, now: float) -> None:
        while self.pending and self.pending[0][0] <= now:
            _, _, direction, payload = heapq.heappop(self.pending)
            try:
                self.sockets[1 - direction].sendto(payload, self.sides[1 - direction].target)
                self.stats["forwarded"][direction] += 1
            except OSError:
                self.stats["send_errors"][direction] += 1

    def run(self, stats_interval: float = 5.0) -> None:
        if not self.sockets:
            self.start()
        next_stats = time.monotonic() + stats_interval
        try:
            while self.running:
                now = time.monotonic()
                timeout = max(0.0, min(0.05, self.pending[0][0] - now)) if self.pending else 0.05
                readable, _, _ = select.select(self.sockets, [], [], timeout)
                for sock in readable:
                    direction = self.sockets.index(sock)
                    try:
                        payload, _source = sock.recvfrom(65535)
                    except BlockingIOError:
                        continue
                    self.stats["received"][direction] += 1
                    if not self._drop(direction):
                        self._schedule(direction, payload)
                self._flush_due(time.monotonic())
                if stats_interval > 0 and time.monotonic() >= next_stats:
                    print(json.dumps({"seed": self.seed, **self.stats}), flush=True)
                    next_stats = time.monotonic() + stats_interval
        finally:
            self.close()


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--a-listen", required=True, type=parse_endpoint, help="proxy endpoint used by peer A")
    parser.add_argument("--a-target", required=True, type=parse_endpoint, help="peer A UDP endpoint")
    parser.add_argument("--b-listen", required=True, type=parse_endpoint, help="proxy endpoint used by peer B")
    parser.add_argument("--b-target", required=True, type=parse_endpoint, help="peer B UDP endpoint")
    parser.add_argument("--delay-ms", type=float, default=0.0, help="fixed one-way delay in each direction")
    parser.add_argument("--jitter-ms", type=float, default=0.0, help="uniform +/- one-way jitter")
    parser.add_argument("--loss", type=float, default=0.0, help="independent per-packet loss probability")
    parser.add_argument("--burst-loss", type=int, default=0, help="consecutive packets dropped when a burst starts")
    parser.add_argument("--burst-probability", type=float, default=0.0, help="probability a burst starts on a packet")
    parser.add_argument("--reorder", type=float, default=0.0, help="probability of adding up to 2*jitter-ms extra delay")
    parser.add_argument("--duplicate", type=float, default=0.0, help="independent per-packet duplication probability")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--stats-interval", type=float, default=5.0)
    args = parser.parse_args(argv)
    if args.stats_interval < 0:
        parser.error("--stats-interval must be non-negative")
    proxy = UdpImpairmentProxy(
        Side(args.a_listen, args.a_target), Side(args.b_listen, args.b_target),
        delay_ms=args.delay_ms, jitter_ms=args.jitter_ms, loss=args.loss,
        burst_loss=args.burst_loss, burst_probability=args.burst_probability,
        reorder=args.reorder, duplicate=args.duplicate, seed=args.seed,
    )
    signal.signal(signal.SIGINT, lambda *_: setattr(proxy, "running", False))
    signal.signal(signal.SIGTERM, lambda *_: setattr(proxy, "running", False))
    print(json.dumps({"event": "proxy_started", "seed": args.seed,
                      "a_listen": args.a_listen, "b_listen": args.b_listen}), flush=True)
    try:
        proxy.run(args.stats_interval)
    except OSError as exc:
        print(f"proxy error: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
