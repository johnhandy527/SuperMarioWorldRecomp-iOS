#!/usr/bin/env python3
"""Run the actual Network.framework TCP Host and Join wrappers as separate processes."""
import re
import select
import socket
import subprocess
import sys
import time


def read_line(proc, timeout):
    ready, _, _ = select.select([proc.stdout], [], [], timeout)
    if not ready:
        return None
    return proc.stdout.readline().rstrip("\n")


def run_once(binary):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])

    host = subprocess.Popen(
        [binary, "host", port], stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, text=True, bufsize=1,
    )
    client = None
    host_lines = []
    client_lines = []
    try:
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            line = read_line(host, max(0, deadline - time.monotonic()))
            if line is None:
                break
            host_lines.append(line)
            if line == "HOST_LISTENING":
                break
        else:
            raise RuntimeError("host listener readiness timed out")
        if "HOST_LISTENING" not in host_lines:
            raise RuntimeError("host failed before listener readiness: " + repr(host_lines))

        client = subprocess.Popen(
            [binary, "join", port], stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, bufsize=1,
        )
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            line = read_line(client, max(0, deadline - time.monotonic()))
            if line is None:
                break
            client_lines.append(line)
            if line.startswith("CLIENT_ACCEPT "):
                break
        if not any(line.startswith("CLIENT_ACCEPT ") for line in client_lines):
            raise RuntimeError("client failed: " + repr(client_lines))

        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            line = read_line(host, max(0, deadline - time.monotonic()))
            if line is None:
                break
            host_lines.append(line)
            if line.startswith("HOST_ACCEPT "):
                break
        host_match = next((re.search(r"session=([0-9a-f]{8})", x) for x in host_lines
                           if x.startswith("HOST_ACCEPT ")), None)
        client_match = next((re.search(r"session=([0-9a-f]{8})", x) for x in client_lines
                             if x.startswith("CLIENT_ACCEPT ")), None)
        if not host_match or not client_match:
            raise RuntimeError("missing session IDs: host=%r client=%r" % (host_lines, client_lines))
        if host_match.group(1) != client_match.group(1):
            raise RuntimeError("TCP peers negotiated different UDP session IDs")
        if client.wait(timeout=5) != 0:
            raise RuntimeError("client process exited unsuccessfully")
        print("PASS separate-process Network.framework TCP Host/Join session=%s" % host_match.group(1))
    finally:
        if client and client.poll() is None:
            client.kill()
            client.wait()
        if host.poll() is None:
            host.terminate()
            try:
                host.wait(timeout=3)
            except subprocess.TimeoutExpired:
                host.kill()
                host.wait()


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: test_direct_ip_networkframework.py EXECUTABLE")
    for _ in range(3):
        run_once(sys.argv[1])


if __name__ == "__main__":
    main()
