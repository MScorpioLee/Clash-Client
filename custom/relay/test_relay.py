import base64
import contextlib
import hashlib
import io
import ipaddress as ip
import json
import os
from pathlib import Path
import socket
import ssl
import tempfile
import threading
import unittest
from unittest.mock import patch

import relay

SOURCE = relay.Source("192.168.43.9", "eth0")


class Validation(unittest.TestCase):
    def test_txt_is_not_text(self):
        raw = b'\x08a=;\x00"\xff.x\x03b=1'
        row = relay.record(SOURCE.home, "_raop._tcp", "客厅; AirPlay", "192.168.43.20", 5000, raw)
        self.assertEqual(base64.b64decode(row['txt']), raw)
        self.assertEqual(json.loads(relay.encoded([row])), {"version": 1, "services": [row]})

    def test_unusable_ads_are_not_forwarded(self):
        for idx, wrong in [(0, "_ipp._tcp"), (1, "x\n"), (1, "猫" * 22), (1, ""),
                           (2, "10.0.0.1"), (2, "::1"), (2, "192.168.43.255"),
                           (2, "192.168.43.0"), (3, 0), (3, 65536),
                           (4, b""), (4, b"\x02a"), (4, b"\x00"*2049)]:
            args = ["_airplay._tcp", "test", "192.168.43.42", 7000, b"\x00"]
            args[idx] = wrong
            with self.assertRaises(ValueError):
                relay.record(SOURCE.home, *args)
        with self.assertRaises(ValueError):
            relay.encoded([{}] * 33)
        with self.assertRaises(ValueError):
            relay.encoded([dict(name="a" * 100000)])

    def test_interface_and_private_address(self):
        self.assertEqual(SOURCE.home, ip.IPv4Network("192.168.43.0/24"))
        for addr in ("0.0.0.0", "192.168.43.0", "192.168.43.255", "8.8.8.8", "127.0.0.1", "::1"):
            with self.assertRaises(ValueError):
                relay.Source(addr, "eth0")
        for iface in ("", "bad/if", "--", "eth1\n", "x"*16):
            with self.assertRaises(ValueError):
                relay.Source(SOURCE.address, iface)

    def test_source_validation(self):
        self.assertEqual(len(relay.networks(["10.88.5.0/24", "192.168.43.9"])), 2)
        for values in [[], ["0.0.0.0/0"], ["192.168.43.0/24","8.8.8.8"], ["192.168.43.1/24"],
                       ["127.0.0.1"], ["::1"], ["10.0.0.1"] * 17]:
            with self.assertRaises(ValueError):
                relay.networks(values)

    def test_expired_or_failed_cache(self):
        cache = relay.Cache(SOURCE)
        with patch("relay.snapshot", side_effect=[b"cached", OSError()]) as mock:
            self.assertEqual(cache.get(), b"cached")
            self.assertEqual(cache.get(), b"cached")
            cache.until = 0
            self.assertIsNone(cache.get())
            self.assertIsNone(cache.get())
            self.assertEqual(mock.call_count, 2)


class AvahiAdapter(unittest.TestCase):
    def test_discovery_via_native_callbacks(self):
        # Exercise the actual ctypes wrappers without running Avahi on macOS.
        import ctypes as c
        from unittest.mock import MagicMock
        lib = MagicMock()
        sessions = {}
        pending = []
        raw = b"\x06k=\x00\xff;/"
        lib.avahi_simple_poll_new.return_value = 1
        lib.avahi_client_new.return_value = 2
        lib.avahi_client_get_state.return_value = 2

        def browser(client, dev, family, kind, domain, flags, callback, unused):
            self.assertEqual((dev, family, domain), (7, 0, b"local"))
            sessions[kind] = callback
            return 3

        def resolve(client, dev, family, name, kind, domain, af, flags, callback, unused):
            pending.append((5 + len(pending), kind, name, callback))
            return pending[-1][0]

        def serialize(txt, ptr, length):
            if ptr:
                c.memmove(ptr, raw, len(raw))
            return len(raw)

        def address(ptr, maximum, value):
            ptr.value = b"192.168.43.29"
            return ptr.value

        def iterate(poll, milliseconds):
            for kind, callback in sessions.items():
                callback(3, 7, 0, 0, b"Living room", kind, b"local", 0, None)
                callback(3, 9, 0, 0, b"Other", kind, b"local", 0, None)
            for ref, kind, name, callback in pending:
                callback(ref, 7, 0, 0, name, kind, b"local", b"test.local", 1, 7000, 20, 0, None)
            sessions[b"_raop._tcp"](3, 7, 0, 1, b"Living room", b"_raop._tcp", b"local", 0, None)
            return 0

        lib.avahi_service_browser_new.side_effect = browser
        lib.avahi_service_resolver_new.side_effect = resolve
        lib.avahi_string_list_serialize.side_effect = serialize
        lib.avahi_address_snprint.side_effect = address
        lib.avahi_simple_poll_iterate.side_effect = iterate
        with patch("relay.ct.CDLL", return_value=lib), patch("relay.socket.if_nametoindex", return_value=7), \
                patch("relay.time.monotonic", side_effect=[0, 0.1, 2]):
            self.assertEqual(relay.browse(SOURCE), [relay.record(SOURCE.home, "_airplay._tcp", "Living room",
                                                          "192.168.43.29", 7000, raw)])
        self.assertEqual(len(pending), 2)
        lib.avahi_client_free.assert_called_once()
        lib.avahi_simple_poll_free.assert_called_once()


class SecureTransport(unittest.TestCase):
    def test_tls_and_pinning_and_auth(self):
        with tempfile.TemporaryDirectory() as temp, patch.object(relay, "STATE", Path(temp)/"state"):
            mask = os.umask(0o077)
            try:
                with contextlib.redirect_stdout(io.StringIO()) as messages:
                    relay.init(SOURCE, ["10.88.5.0/24"])
            finally:
                os.umask(mask)
            bind, source, allow, token, context = relay.settings()
            self.assertEqual(source, SOURCE)
            self.assertEqual(bind, (SOURCE.address, relay.PORT))
            pair = json.loads((relay.STATE / "pairing.json").read_text())
            self.assertEqual(set(pair), {"version", "pin", "token", "address", "port"})
            self.assertNotIn(token, messages.getvalue())
            self.assertEqual(pair["port"], 18784)
            self.assertEqual(pair["address"], "192.168.43.9")
            self.assertEqual(allow, relay.networks(["10.88.5.0/24", "192.168.43.9/32"]))
            with self.assertRaises(FileExistsError):
                relay.init(SOURCE, ["10.88.5.0/24"])
            ctx = ssl.create_default_context(cafile=str(relay.STATE / "server.pem"))
            with relay.Relay(("127.0.0.1", 0), source, allow, token, context) as server:
                self.assertFalse(server.verify_request(None, ("127.0.0.1", 123)))
                self.assertFalse(server.verify_request(None, ("192.168.43.15", 123)))
                self.assertTrue(server.verify_request(None, ("10.88.5.23", 123)))
                server.allow = [ip.IPv4Network("127.0.0.1/32")]
                listener = threading.Thread(target=server.serve_forever, daemon=True)
                listener.start()

                def request(path="/v1/services", authorization=""):
                    with socket.create_connection(server.server_address, timeout=3) as s:
                        with ctx.wrap_socket(s, server_hostname=pair["address"]) as tls:
                            pin = hashlib.sha256(tls.getpeercert(True)).hexdigest()
                            self.assertTrue(pin == pair["pin"])
                            tls.sendall((f"GET {path} HTTP/1.1\r\nHost: local\r\n"
                                         f"Authorization: Bearer {authorization}\r\n\r\n").encode())
                            with tls.makefile("rb") as file:
                                data = file.read()
                            self.assertNotIn(token.encode(), data)
                            head, _, body = data.partition(b"\r\n\r\n")
                            return int(head.split()[1]), body
                try:
                    with patch("relay.snapshot", return_value=relay.encoded([])) as scan:
                        self.assertEqual(request()[0], 401)
                        self.assertEqual(request(authorization="abc")[0], 401)
                        self.assertEqual(request(authorization=token+"\r\nAuthorization: Bearer "+token)[0], 401)
                        self.assertEqual(request("/v1/services?arg=1", token)[0], 404)
                        self.assertFalse(scan.called)
                        status, body = request(authorization=token)
                        self.assertEqual(status, 200)
                        self.assertEqual(json.loads(body), dict(version=1, services=[]))
                    with patch("relay.snapshot", side_effect=OSError()):
                        server.cache.until = 0
                        self.assertEqual(request(authorization=token)[0], 503)
                finally:
                    server.shutdown()
                    listener.join(timeout=2)
            file = relay.STATE / "pairing.json"
            file.chmod(0o644)
            with self.assertRaises(ValueError):
                relay.settings()
            file.chmod(0o600)
            pair["pin"] = "0" * 64
            file.write_text(json.dumps(pair))
            with self.assertRaises(ValueError):
                relay.settings()


if __name__ == "__main__":
    unittest.main()
