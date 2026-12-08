#!/usr/bin/env python3
from __future__ import annotations

import socket
import threading
import time
import unittest

from udp_impairment_proxy import Side, UdpImpairmentProxy


def free_port() -> int:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    sock.close()
    return port


class UdpImpairmentProxyTests(unittest.TestCase):
    def test_seed_repeats_loss_decisions(self):
        sides = (Side(("127.0.0.1", 1), ("127.0.0.1", 2)),
                 Side(("127.0.0.1", 3), ("127.0.0.1", 4)))
        a = UdpImpairmentProxy(*sides, loss=0.37, seed=991)
        b = UdpImpairmentProxy(*sides, loss=0.37, seed=991)
        self.assertEqual([a._drop(0) for _ in range(200)],
                         [b._drop(0) for _ in range(200)])

    def test_burst_loss_drops_exact_run_length(self):
        sides = (Side(("127.0.0.1", 1), ("127.0.0.1", 2)),
                 Side(("127.0.0.1", 3), ("127.0.0.1", 4)))
        proxy = UdpImpairmentProxy(*sides, burst_loss=4,
                                   burst_probability=1.0, seed=2)
        self.assertEqual([proxy._drop(0) for _ in range(4)], [True] * 4)
        proxy.burst_probability = 0.0
        self.assertFalse(proxy._drop(0))
        self.assertEqual(proxy.stats["dropped_burst"][0], 4)

    def test_bidirectional_clean_forwarding(self):
        peer_a = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        peer_b = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        peer_a.bind(("127.0.0.1", 0))
        peer_b.bind(("127.0.0.1", 0))
        peer_a.settimeout(1.0)
        peer_b.settimeout(1.0)
        proxy_a = ("127.0.0.1", free_port())
        proxy_b = ("127.0.0.1", free_port())
        proxy = UdpImpairmentProxy(
            Side(proxy_a, peer_a.getsockname()),
            Side(proxy_b, peer_b.getsockname()), seed=5)
        thread = threading.Thread(target=proxy.run, kwargs={"stats_interval": 0},
                                  daemon=True)
        try:
            thread.start()
            deadline = time.monotonic() + 1
            while len(proxy.sockets) != 2 and time.monotonic() < deadline:
                time.sleep(0.005)
            peer_a.sendto(b"from-a", proxy_a)
            self.assertEqual(peer_b.recvfrom(64)[0], b"from-a")
            peer_b.sendto(b"from-b", proxy_b)
            self.assertEqual(peer_a.recvfrom(64)[0], b"from-b")
        finally:
            proxy.running = False
            thread.join(timeout=1)
            peer_a.close()
            peer_b.close()
        self.assertFalse(thread.is_alive())

    def test_fixed_delay_is_applied_in_both_directions(self):
        peer_a = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        peer_b = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        peer_a.bind(("127.0.0.1", 0))
        peer_b.bind(("127.0.0.1", 0))
        peer_a.settimeout(1.0)
        peer_b.settimeout(1.0)
        proxy_a = ("127.0.0.1", free_port())
        proxy_b = ("127.0.0.1", free_port())
        proxy = UdpImpairmentProxy(
            Side(proxy_a, peer_a.getsockname()),
            Side(proxy_b, peer_b.getsockname()), delay_ms=15, seed=17)

        def echo_peer():
            try:
                payload, source = peer_b.recvfrom(64)
                peer_b.sendto(payload, source)
            except OSError:
                pass

        echo = threading.Thread(target=echo_peer, daemon=True)
        thread = threading.Thread(target=proxy.run, kwargs={"stats_interval": 0},
                                  daemon=True)
        try:
            thread.start()
            deadline = time.monotonic() + 1
            while len(proxy.sockets) != 2 and time.monotonic() < deadline:
                time.sleep(0.005)
            echo.start()
            started = time.monotonic()
            peer_a.sendto(b"round-trip", proxy_a)
            self.assertEqual(peer_a.recvfrom(64)[0], b"round-trip")
            self.assertGreaterEqual(time.monotonic() - started, 0.02)
        finally:
            proxy.running = False
            thread.join(timeout=1)
            peer_a.close()
            peer_b.close()

    def test_full_loss_drops_every_packet(self):
        sides = (Side(("127.0.0.1", 1), ("127.0.0.1", 2)),
                 Side(("127.0.0.1", 3), ("127.0.0.1", 4)))
        proxy = UdpImpairmentProxy(*sides, loss=1.0, seed=31)
        self.assertTrue(all(proxy._drop(0) for _ in range(20)))
        self.assertEqual(proxy.stats["dropped_random"][0], 20)

    def test_seeded_jitter_reorder_and_duplicate_schedule(self):
        from unittest.mock import patch

        sides = (Side(("127.0.0.1", 1), ("127.0.0.1", 2)),
                 Side(("127.0.0.1", 3), ("127.0.0.1", 4)))

        def scheduled(seed):
            proxy = UdpImpairmentProxy(*sides, delay_ms=20, jitter_ms=20,
                                       reorder=1.0, duplicate=1.0, seed=seed)
            with patch("udp_impairment_proxy.time.monotonic", return_value=100.0):
                for index in range(20):
                    proxy._schedule(0, str(index).encode())
            return sorted(proxy.pending), proxy.stats["duplicated"][0]

        first, duplicated = scheduled(9)
        second, duplicated_again = scheduled(9)
        self.assertEqual(first, second)
        self.assertEqual(duplicated, 20)
        self.assertEqual(duplicated_again, 20)
        delivery_order = [int(item[3]) for item in first if item[1] % 2 == 1]
        self.assertNotEqual(delivery_order, list(range(20)))

    def test_latency_and_loss_profile_matrix(self):
        from unittest.mock import patch

        sides = (Side(("127.0.0.1", 1), ("127.0.0.1", 2)),
                 Side(("127.0.0.1", 3), ("127.0.0.1", 4)))
        for delay_ms in (50, 100, 150, 250):
            proxy = UdpImpairmentProxy(*sides, delay_ms=delay_ms, seed=41)
            with patch("udp_impairment_proxy.time.monotonic", return_value=10.0):
                proxy._schedule(0, b"latency")
            self.assertAlmostEqual(proxy.pending[0][0] - 10.0,
                                   delay_ms / 1000.0, places=6)

        for loss_rate in (0.01, 0.03, 0.05, 0.10):
            first = UdpImpairmentProxy(*sides, loss=loss_rate, seed=2026)
            second = UdpImpairmentProxy(*sides, loss=loss_rate, seed=2026)
            count = 10000
            dropped_a = sum(first._drop(0) for _ in range(count))
            dropped_b = sum(second._drop(0) for _ in range(count))
            self.assertEqual(dropped_a, dropped_b)
            expected = count * loss_rate
            tolerance = 5 * (count * loss_rate * (1 - loss_rate)) ** 0.5
            self.assertLess(abs(dropped_a - expected), tolerance)

    def test_burst_length_matrix(self):
        sides = (Side(("127.0.0.1", 1), ("127.0.0.1", 2)),
                 Side(("127.0.0.1", 3), ("127.0.0.1", 4)))
        for burst_length in (3, 5, 10, 30):
            proxy = UdpImpairmentProxy(*sides, burst_loss=burst_length,
                                       burst_probability=1.0, seed=burst_length)
            self.assertTrue(all(proxy._drop(1) for _ in range(burst_length)))
            proxy.burst_probability = 0.0
            self.assertFalse(proxy._drop(1))
            self.assertEqual(proxy.stats["dropped_burst"][1], burst_length)


if __name__ == "__main__":
    unittest.main()
