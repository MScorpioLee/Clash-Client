#!/usr/bin/env python3
"""An on-demand, read-only AirPlay DNS-SD relay for the home VPN."""
import argparse
import base64
import ctypes as ct
from dataclasses import dataclass
import hashlib
import hmac
import ipaddress as ip
import json
import os
from pathlib import Path
import re
import secrets
import socket
import socketserver
import ssl
import subprocess
import sys
import threading
import time

STATE = Path("state")
PORT = 18784
KINDS = ("_airplay._tcp", "_raop._tcp")
MAX_SERVICES = 32
MAX_TXT = 2048
MAX_JSON = 96 * 1024
PRIVATE = tuple(map(ip.IPv4Network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))


@dataclass(frozen=True)
class Source:
    address: str
    interface: str

    def __post_init__(self):
        addr = ip.IPv4Address(self.address)
        if (not isinstance(self.address, str) or not any(addr in network for network in PRIVATE)
                or addr in (self.home.network_address, self.home.broadcast_address)
                or not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,14}", self.interface)):
            raise ValueError("invalid NAS address or interface")

    @property
    def home(self):
        return ip.IPv4Network(self.address + "/24", strict=False)


def record(home, kind, name, address, port, txt):
    """Accept only complete, local IPv4 service descriptions."""
    address = ip.IPv4Address(address)
    if (kind not in KINDS or not name or len(name.encode()) > 63
            or any(ord(x) < 32 or ord(x) == 127 for x in name)
            or address not in home or address in (home.network_address, home.broadcast_address)
            or not 1 <= port <= 65535 or not 1 <= len(txt) <= MAX_TXT):
        raise ValueError("invalid service")
    offset = 0
    while offset < len(txt):
        offset += 1 + txt[offset]
    if offset != len(txt):
        raise ValueError("malformed TXT")
    return dict(type=kind, name=name, address=str(address), port=port,
                txt=base64.b64encode(txt).decode("ascii"))


def browse(source):
    # Use libavahi directly. avahi-browse's display formatting is lossy for
    # binary TXT entries, especially embedded NUL, quotes and delimiters.
    common = ct.CDLL("libavahi-common.so.3")
    avahi = ct.CDLL("libavahi-client.so.3")
    P, I, U, S, N = ct.c_void_p, ct.c_int, ct.c_uint, ct.c_char_p, ct.c_size_t
    browser_cb = ct.CFUNCTYPE(None, P, I, I, I, S, S, S, U, P)
    resolver_cb = ct.CFUNCTYPE(None, P, I, I, I, S, S, S, S, P, ct.c_uint16, P, U, P)

    def bind(lib, name, result, *args):
        fn = getattr(lib, "avahi_" + name)
        fn.restype, fn.argtypes = result, args
        return fn

    new_poll = bind(common, "simple_poll_new", P)
    poll_api = bind(common, "simple_poll_get", P, P)
    iterate = bind(common, "simple_poll_iterate", I, P, I)
    free_poll = bind(common, "simple_poll_free", None, P)
    address_text = bind(common, "address_snprint", S, P, N, P)
    serialize = bind(common, "string_list_serialize", N, P, P, N)
    new_client = bind(avahi, "client_new", P, P, I, P, P, P)
    client_state = bind(avahi, "client_get_state", I, P)
    free_client = bind(avahi, "client_free", None, P)
    new_browser = bind(avahi, "service_browser_new", P, P, I, I, S, S, I, browser_cb, P)
    new_resolver = bind(avahi, "service_resolver_new", P, P, I, I, S, S, S, I, I, resolver_cb, P)
    free_resolver = bind(avahi, "service_resolver_free", I, P)
    interface = socket.if_nametoindex(source.interface)
    ipv4, client_failure = 0, 100
    new, remove, failure, resolved = 0, 1, 4, 0
    rows, resolvers = {}, {}
    failed = False

    @resolver_cb
    def on_resolution(ref, dev, proto, event, name, kind, domain, host, addr, port, txt, flags, data):
        nonlocal failed
        try:
            key = (kind, name)
            if dev != interface or proto != ipv4 or resolvers.get(key) != ref:
                return
            rows.pop(key, None)
            if event != resolved or not addr:
                return
            buf = ct.create_string_buffer(48)
            if not address_text(buf, len(buf), addr):
                return
            size = serialize(txt, None, 0)
            if not 1 <= size <= MAX_TXT:
                return
            raw = ct.create_string_buffer(size)
            if serialize(txt, raw, size) != size:
                return
            rows[key] = record(source.home, kind.decode("ascii"), name.decode("utf-8"),
                               buf.value.decode("ascii"), port, raw.raw)
        except ValueError:
            # Ignore malformed or non-LAN advertisements.
            return
        except Exception:
            failed = True

    @browser_cb
    def on_service(ref, dev, proto, event, name, kind, domain, flags, data):
        nonlocal failed
        try:
            if event == failure:
                failed = True
                return
            if (event not in (new, remove) or dev != interface or proto != ipv4
                    or not name or not domain or domain.lower().rstrip(b".") != b"local"):
                return
            key = (kind, name)
            if event == remove:
                rows.pop(key, None)
                if key in resolvers:
                    free_resolver(resolvers.pop(key))
            elif key not in resolvers and len(resolvers) < MAX_SERVICES:
                handle = new_resolver(client, dev, proto, name, kind, domain, ipv4,
                                      0, on_resolution, None)
                if handle:
                    resolvers[key] = handle
                else:
                    failed = True
        except Exception:
            failed = True

    poll = new_poll()
    if not poll:
        raise RuntimeError("Avahi poll unavailable")
    client = None
    try:
        client = new_client(poll_api(poll), 0, None, None, None)
        if not client:
            raise RuntimeError("Avahi client unavailable")
        for kind in KINDS:
            if not new_browser(client, interface, ipv4, kind.encode(), b"local", 0, on_service, None):
                raise RuntimeError("Avahi browse unavailable")
        stop = time.monotonic() + 1.8
        while time.monotonic() < stop:
            if iterate(poll, 100) or failed or client_state(client) == client_failure:
                raise RuntimeError("Avahi browse failed")
        return [rows[k] for k in sorted(rows)]
    finally:
        if client:
            free_client(client)  # also frees its browsers and resolvers
        free_poll(poll)


def encoded(rows):
    if len(rows) > MAX_SERVICES:
        raise ValueError("service count")
    payload = json.dumps(dict(version=1, services=rows), separators=(",", ":"),
                         ensure_ascii=False).encode("utf-8")
    if len(payload) > MAX_JSON:
        raise ValueError("response length")
    return payload


def snapshot(source):
    # Bound native calls and isolate libavahi from the TLS server process.
    result = subprocess.run([sys.executable, "-I", str(Path(__file__).resolve()), "_snapshot",
                             "--address", source.address, "--interface", source.interface],
                            capture_output=True, timeout=4, check=True)
    data = result.stdout
    if len(data) > MAX_JSON:
        raise ValueError("snapshot length")
    return data


class Cache:
    def __init__(self, source):
        self.source = source
        self.lock = threading.Lock()
        self.until = 0
        self.data = None

    def get(self):
        if not self.lock.acquire(timeout=4.5):
            return None
        try:
            if time.monotonic() >= self.until:
                try:
                    self.data = snapshot(self.source)
                except (ValueError, subprocess.SubprocessError, OSError):
                    self.data = None
                self.until = time.monotonic() + (4 if self.data is not None else 2)
            return self.data
        finally:
            self.lock.release()


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(3)
        try:
            with self.server.context.wrap_socket(self.request, server_side=True) as conn:
                self.respond(conn)
        except (OSError, ValueError):
            return

    def respond(self, conn):
        def send(status, body=b"{}"):
            conn.sendall((f"HTTP/1.1 {status}\r\nContent-Type: application/json\r\n"
                          f"Content-Length: {len(body)}\r\nCache-Control: no-store\r\n"
                          "Connection: close\r\n\r\n").encode("ascii") + body)

        headers = bytearray()
        deadline = time.monotonic() + 3
        while b"\r\n\r\n" not in headers:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or len(headers) >= 8192:
                return
            conn.settimeout(remaining)
            chunk = conn.recv(8192 - len(headers))
            if not chunk:
                return
            headers.extend(chunk)
        conn.settimeout(3)
        lines = bytes(headers).split(b"\r\n\r\n", 1)[0].split(b"\r\n")
        if lines[0] not in (b"GET /v1/services HTTP/1.1", b"GET /v1/services HTTP/1.0"):
            return send("404 Not Found")
        credentials = []
        for line in lines[1:]:
            key, sep, val = line.partition(b":")
            if not sep or not key or key.strip() != key:
                return send("400 Bad Request")
            if key.lower() == b"authorization":
                credentials.append(val.strip())
        if len(credentials) != 1 or not hmac.compare_digest(credentials[0], self.server.auth):
            return send("401 Unauthorized")
        data = self.server.cache.get()
        if data is None:
            return send("503 Service Unavailable")
        return send("200 OK", data)


class Relay(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 8

    def __init__(self, bind, source, allow, auth, context):
        self.allow = allow
        self.auth = ("Bearer " + auth).encode("ascii")
        self.context = context
        self.cache = Cache(source)
        self.slots = threading.BoundedSemaphore(8)
        super().__init__(bind, Handler)

    def verify_request(self, request, client_address):
        addr = ip.IPv4Address(client_address[0])
        return any(addr in net for net in self.allow)

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):
            return self.shutdown_request(request)
        try:
            super().process_request(request, client_address)
        except Exception:
            self.slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()

    def handle_error(self, request, client_address):
        # Never log request data or headers.
        print("Client request failed.", file=sys.stderr)


def networks(sources):
    if not isinstance(sources, list) or not 1 <= len(sources) <= 16:
        raise ValueError("invalid source count")
    allow = [ip.IPv4Network(s) for s in sources]
    if any(not any(net.subnet_of(block) for block in PRIVATE) for net in allow):
        raise ValueError("invalid source network")
    return allow


def fingerprint():
    pem = (STATE / "server.pem").read_text(encoding="ascii")
    return hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).hexdigest()


def init(source, sources, port=PORT):
    if not 1024 <= port <= 65535:
        raise ValueError("invalid port")
    allow = networks(sources)
    local = ip.IPv4Address(source.address)
    if not any(local in network for network in allow):
        allow = networks(sources + [source.address + "/32"])
    STATE.mkdir(mode=0o700)
    config = f"""[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=Home Discovery
[ext]
subjectAltName=IP:{source.address}
basicConstraints=critical,CA:FALSE
extendedKeyUsage=serverAuth
keyUsage=critical,digitalSignature
"""
    (STATE / "server.cnf").write_text(config, encoding="ascii")
    subprocess.run(["openssl", "req", "-x509", "-newkey", "ec",
                    "-pkeyopt", "ec_paramgen_curve:prime256v1", "-sha256", "-nodes",
                    "-days", "730", "-config", "server.cnf", "-keyout", "server.key", "-out", "server.pem"],
                   check=True, cwd=STATE, capture_output=True, timeout=15)
    pair = dict(version=1, address=source.address, port=port, pin=fingerprint(), token=secrets.token_hex(32))
    server = dict(interface=source.interface, address=source.address, port=port, allow=list(map(str, allow)))
    for fn, content in (("server.json", server), ("pairing.json", pair)):
        with (STATE / fn).open("x", encoding="utf-8") as file:
            json.dump(content, file, separators=(",", ":"))
    print("Created private state/ directory. Transfer only pairing.json.")


def settings():
    for file in (STATE, *(STATE / s for s in ("server.key", "server.pem", "server.json", "pairing.json"))):
        stat = file.lstat()
        if file.is_symlink() or stat.st_uid != os.geteuid() or stat.st_mode & 0o077:
            raise ValueError("insecure state permissions")
    pair = json.loads((STATE / "pairing.json").read_bytes())
    server = json.loads((STATE / "server.json").read_bytes())
    source = Source(server["address"], server["interface"])
    port = server["port"]
    if (pair["version"] != 1 or pair["address"] != source.address or pair["port"] != port
            or not isinstance(port, int) or not 1024 <= port <= 65535
            or pair["pin"] != fingerprint() or not re.fullmatch(r"[0-9a-f]{64}", pair["token"])):
        raise ValueError("unexpected pairing data")
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(STATE / "server.pem", STATE / "server.key")
    return (source.address, port), source, networks(server["allow"]), pair["token"], context


def probe():
    """End-to-end self-check without writing credentials to stdout or argv."""
    bind, source, _, token, _ = settings()
    context = ssl.create_default_context(cafile=str(STATE / "server.pem"))
    with socket.create_connection(bind, timeout=7) as sock:
        with context.wrap_socket(sock, server_hostname=source.address) as conn:
            pin = hashlib.sha256(conn.getpeercert(binary_form=True)).hexdigest()
            if not hmac.compare_digest(pin, fingerprint()):
                raise ValueError("certificate mismatch")
            conn.sendall((f"GET /v1/services HTTP/1.1\r\nHost: {source.address}\r\n"
                          f"Authorization: Bearer {token}\r\nConnection: close\r\n\r\n").encode())
            with conn.makefile("rb") as file:
                head, _, body = file.read(MAX_JSON + 1024).partition(b"\r\n\r\n")
            if not head.startswith(b"HTTP/1.1 200 "):
                raise ValueError("probe failed")
            return body


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="command", required=True)
    for name in ("check", "init", "_snapshot"):
        sub = modes.add_parser(name)
        sub.add_argument("--address", required=True, help="NAS LAN IPv4 address (assumes /24)")
        sub.add_argument("--interface", required=True, help="NAS LAN interface for Avahi")
        if name == "init":
            sub.add_argument("--allow", action="append", required=True, help="Allowed VPN source CIDR (repeatable)")
            sub.add_argument("--port", type=int, default=PORT)
    modes.add_parser("probe")
    modes.add_parser("serve")
    args = parser.parse_args()
    if args.command in ("_snapshot", "check", "init"):
        source = Source(args.address, args.interface)
    if args.command == "_snapshot":
        sys.stdout.buffer.write(encoded(browse(source)))
    elif args.command in ("check", "probe"):
        rows = json.loads(snapshot(source) if args.command == "check" else probe())["services"]
        print("OK", {k: sum(s["type"] == k for s in rows) for k in KINDS})
    elif args.command == "init":
        init(source, args.allow, args.port)
    else:
        if os.geteuid() == 0:
            raise ValueError("run under an unprivileged account")
        with Relay(*settings()) as server:
            print("Serving home discovery.", flush=True)
            server.serve_forever()


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        sys.exit(f"Discovery unavailable ({type(error).__name__}). Check Avahi, interface, port and private state.")
