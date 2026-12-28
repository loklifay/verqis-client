library;

/// The probe responder, embedded as text and base64-carried into the
/// container hook, where only `python3` is needed to run it. The standard
/// library alone. A test runs this very string over loopback.
const String probeResponderSource = r'''
#!/usr/bin/env python3
# Written by the Verqis client. Answers an active probe on the obfuscation
# port so it looks like a live service of the protocol the tunnel mimics,
# instead of a port that stays silent. It never touches the tunnel: the kernel
# redirects only probe-shaped datagrams here, and conntrack restores the source
# port of the reply to the obfuscation port.
#
# usage: probe_responder.py <listen-port> <dns|stun|quic|dtls|sip>
#
# A reply is never larger than the datagram that triggered it, and each source
# address is answered at most a few times a window, so the responder cannot be
# turned into a reflector.

import socket
import struct
import sys
import time

_WINDOW_SECONDS = 10.0
_PER_WINDOW = 5
_MAX_TRACKED = 4096


class _RateLimiter:
    """A coarse per-source budget that forgets everything each window."""

    def __init__(self):
        self._window = 0.0
        self._seen = {}

    def allow(self, address):
        now = time.monotonic()
        if now - self._window >= _WINDOW_SECONDS:
            self._window = now
            self._seen = {}
        count = self._seen.get(address, 0)
        if count >= _PER_WINDOW or len(self._seen) >= _MAX_TRACKED:
            return False
        self._seen[address] = count + 1
        return True


def _dns_reply(request):
    if len(request) < 12:
        return None
    # Walk the single question so the answer carries it back unchanged.
    offset = 12
    while offset < len(request):
        length = request[offset]
        if length == 0:
            offset += 1
            break
        if length & 0xC0:
            return None
        offset += length + 1
    else:
        return None
    offset += 4  # QTYPE and QCLASS
    if offset > len(request):
        return None
    header = request[0:2] + struct.pack(">HHHHH", 0x8185, 1, 0, 0, 0)
    return header + request[12:offset]


def _stun_reply(request, peer):
    if len(request) < 20:
        return None
    # Bytes 4..20 are the magic cookie and the transaction id, echoed whole.
    transaction = request[4:20]
    address, port = peer
    packed = socket.inet_aton(address)
    xport = port ^ 0x2112
    xaddr = bytes(byte ^ cookie for byte, cookie in zip(packed, request[4:8]))
    attribute = struct.pack(">HHBBH", 0x0020, 8, 0, 0x01, xport) + xaddr
    reply = struct.pack(">HH", 0x0101, len(attribute)) + transaction + attribute
    if len(reply) > len(request):
        reply = struct.pack(">HH", 0x0101, 0) + transaction
    return reply


def _quic_reply(request):
    if len(request) < 7 or not request[0] & 0x80:
        return None
    destination_length = request[5]
    scid_start = 6 + destination_length
    if scid_start >= len(request):
        return None
    source_length = request[scid_start]
    source_end = scid_start + 1 + source_length
    if source_end > len(request):
        return None
    destination = request[6 : 6 + destination_length]
    source = request[scid_start + 1 : source_end]
    # Version Negotiation: version zero, the peer's identifiers swapped, and one
    # reserved version so the client is told nothing it supports is offered.
    reply = (
        bytes([request[0] | 0x80])
        + b"\x00\x00\x00\x00"
        + bytes([len(source)])
        + source
        + bytes([len(destination)])
        + destination
        + b"\x1a\x2a\x3a\x4a"
    )
    if len(reply) > len(request):
        return None
    return reply


def _dtls_reply(request):
    if len(request) < 13 or request[0] != 0x16:
        return None
    sequence = request[5:11]  # epoch and record sequence, echoed back
    body = b"\xfe\xfd\x00"  # server_version and an empty cookie
    length = struct.pack(">I", len(body))[1:]  # a 24-bit length
    handshake = (
        b"\x03"  # hello_verify_request
        + length
        + b"\x00\x00"  # message sequence
        + b"\x00\x00\x00"  # fragment offset
        + length  # fragment length
        + body
    )
    record = (
        b"\x16\xfe\xfd\x00\x00"
        + sequence
        + struct.pack(">H", len(handshake))
        + handshake
    )
    if len(record) > len(request):
        return None
    return record


def _sip_reply(request):
    try:
        text = request.decode("ascii")
    except UnicodeDecodeError:
        return None
    if not text.startswith("OPTIONS "):
        return None
    wanted = ("via", "from", "to", "call-id", "cseq")
    lines = []
    for line in text.split("\r\n"):
        name = line.split(":", 1)[0].strip().lower()
        if name in wanted:
            lines.append(line)
    reply = "SIP/2.0 200 OK\r\n" + "\r\n".join(lines) + "\r\nContent-Length: 0\r\n\r\n"
    encoded = reply.encode("ascii")
    if len(encoded) > len(request):
        return None
    return encoded


def _build(kind, request, peer):
    if kind == "dns":
        return _dns_reply(request)
    if kind == "stun":
        return _stun_reply(request, peer)
    if kind == "quic":
        return _quic_reply(request)
    if kind == "dtls":
        return _dtls_reply(request)
    if kind == "sip":
        return _sip_reply(request)
    return None


def main(argv):
    if len(argv) != 3:
        return 2
    port = int(argv[1])
    kind = argv[2]
    if kind not in ("dns", "stun", "quic", "dtls", "sip"):
        return 2

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("", port))
    limiter = _RateLimiter()

    while True:
        try:
            request, peer = sock.recvfrom(2048)
        except OSError:
            continue
        if not limiter.allow(peer[0]):
            continue
        reply = _build(kind, request, peer)
        if reply:
            try:
                sock.sendto(reply, peer)
            except OSError:
                pass
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
''';
