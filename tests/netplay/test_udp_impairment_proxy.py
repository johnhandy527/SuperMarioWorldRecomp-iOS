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


if __name__ == "__main__":
    unittest.main()
