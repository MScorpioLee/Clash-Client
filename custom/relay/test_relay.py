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
        self.assertEqual(json.loads(relay.encoded([row])), {"version": 1, "services": [row], "catalog": [], "truncated": False})

    def test_unusable_ads_are_not_forwarded(self):
        for idx, wrong in [(0, "_ipp._invalid"), (1, "x\n"), (1, "猫" * 22), (1, ""),
                           (2, "10.0.0.1"), (2, "::1"), (2, "192.168.43.255"),
                           (2, "192.168.43.0"), (3, 0), (3, 65536),
                           (4, b"\x02a"), (4, b"\x00"*2049)]:
            args = ["_airplay._tcp", "test", "192.168.43.42", 7000, b"\x00"]
            args[idx] = wrong
            with self.assertRaises(ValueError):
                relay.record(SOURCE.home, *args)

    def test_generic_services_and_empty_txt(self):
        def make(kind, port=1234, txt=b""):
            return relay.record(SOURCE.home, kind, "客厅", "192.168.43.20", port, txt)
        for invalid in ("", "_meta", "name._tcp", "_no._udp.local.", "_services._dns-sd._udp",
                        "__foo._tcp", "_x.._tcp", "_x\u0000._tcp", "_猫._udp", "_x._quic",
                        "_a" + "0" * 62 + "._tcp"):
            with self.assertRaises(ValueError):
                make(invalid)
        raw = b"\x04a=\xff\x00"
        for kind in relay.PUBLISHABLE:
            row = make(kind.upper(), txt=raw)
            self.assertEqual(row["type"], kind)
            self.assertEqual(base64.b64decode(row["txt"]), raw)
            self.assertNotIn("txtOmitted", row)
            empty = make(kind)
            self.assertEqual(empty["txt"], "AA==")
            self.assertNotIn("txtOmitted", empty)
        for row in (make("_vendor_foo-bar._udp", txt=raw),
                    make("_custom-service-type-with-no-known-decoder._tcp", txt=raw),
                    make("_device-info._tcp", 0, raw), make("_ipp._tcp", txt=b"\x00"*2049)):
            self.assertEqual(row["txt"], "AA==")
            self.assertTrue(row["txtOmitted"])
        rows = [make("_smb._tcp"), make("_airplay._tcp"), make("_raop._tcp"),
                make("_meshcop._udp"), make("_trim_media._tcp"), make("_new._udp")]
        data = json.loads(relay.encoded(rows))
        self.assertEqual(data["services"], rows[1:3])
        self.assertEqual(len(data["catalog"]), 4)
        self.assertFalse(data["truncated"])
        self.assertEqual(relay.counts(data), {r["type"]: 1 for r in rows})
        self.assertNotIn("客厅", repr(relay.counts(data)))
        self.assertEqual(relay.counts(dict(services=[])), dict.fromkeys(relay.LEGACY, 0))
        self.assertTrue(json.loads(relay.encoded([], True))["truncated"])

    def test_limits_keep_legacy_and_maximize_browsable_services(self):
        def make(kind, name, binary=b"\x00"):
            return relay.record(SOURCE.home, kind, name, "192.168.43.20", 1025, binary)
        audio = [make("_airplay._tcp", str(i)) for i in range(36)]
        others = [make("_smb._tcp", "server " + str(i)) for i in range(300)]
        result = json.loads(relay.encoded(others + audio))
        self.assertEqual(len(result["services"]), 32)
        self.assertEqual(len(result["catalog"]), 224)
        self.assertTrue(result["truncated"])
        duplicate = [make("_ipp._tcp", name) for name in ("CAFÉ", "Cafe\u0301", "café")]
        self.assertEqual(len(json.loads(relay.encoded(duplicate))["catalog"]), 1)
        bloated = [make("_ipp._tcp", "打印机" + str(i), b"\xff" + b"A"*255 + b"\x00"*1792)
                   for i in range(256)]
        payload = relay.encoded(bloated)
        self.assertLessEqual(len(payload), relay.MAX_JSON)
        result = json.loads(payload)
        self.assertTrue(result["truncated"])
        self.assertEqual(len(result["catalog"]), 256)
        self.assertTrue(any(r.get("txtOmitted") for r in result["catalog"]))
        self.assertTrue(any(not r.get("txtOmitted") for r in result["catalog"]))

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

        def types(client, dev, family, domain, flags, callback, unused):
            self.assertEqual((dev, family, domain), (7, -1, b"local"))
            for kind in (b"_airplay._tcp", b"_smb._tcp", b"_SMB._TCP", b"_my_thing._udp",
                         b"_services._dns-sd._udp", b"_x._quic", b"_device-info._tcp"):
                callback(4, 7, 0, 0, kind, b"local", 0, None)
            callback(4, 7, 1, 0, b"_trim_media._tcp", b"local.", 0, None)
            callback(4, 7, 0, 0, b"_foreign._tcp", b"external", 0, None)
            callback(4, 8, 0, 0, b"_other._tcp", b"local", 0, None)
            return 4

        def browser(client, dev, family, kind, domain, flags, callback, unused):
            self.assertEqual((dev, family, domain), (7, -1, b"local"))
            sessions[kind] = callback
            return 3

        def resolve(client, dev, family, name, kind, domain, af, flags, callback, unused):
            self.assertEqual((dev, af), (7, 0))
            pending.append((5 + len(pending), kind, name, family, callback))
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
                family = int(kind == b"_trim_media._tcp")
                callback(3, 7, family, 0, b"Living room", kind, b"local", 0, None)
                callback(3, 9, 0, 0, b"Other", kind, b"local", 0, None)
                callback(3, 7, 0, 0, b"Bad domain", kind, b"external", 0, None)
            sessions[b"_smb._tcp"](3, 7, 1, 0, b"Living room", b"_smb._tcp", b"local", 0, None)
            sessions[b"_smb._tcp"](3, 7, 0, 0, b"bad\xff", b"_smb._tcp", b"local", 0, None)
            for ref, kind, name, family, callback in pending:
                txt = None if kind == b"_smb._tcp" else 20
                port = 0 if kind == b"_device-info._tcp" else 7000
                callback(ref, 7, family, 0, name, kind, b"local", b"test.local", 1, port, txt, 0, None)
            sessions[b"_raop._tcp"](3, 7, 0, 1, b"Living room", b"_raop._tcp", b"local", 0, None)
            sessions[b"_smb._tcp"](3, 7, 0, 1, b"Living room", b"_smb._tcp", b"local", 0, None)
            return 0

        lib.avahi_service_type_browser_new.side_effect = types
        lib.avahi_service_browser_new.side_effect = browser
        lib.avahi_service_resolver_new.side_effect = resolve
        lib.avahi_string_list_serialize.side_effect = serialize
        lib.avahi_address_snprint.side_effect = address
        lib.avahi_simple_poll_iterate.side_effect = iterate
        with patch("relay.ct.CDLL", return_value=lib), patch("relay.socket.if_nametoindex", return_value=7), \
                patch("relay.time.monotonic", side_effect=[0, 0.1, 3]):
            data = json.loads(relay.encoded(*relay.browse(SOURCE)))
        self.assertFalse(data["truncated"])
        self.assertEqual(data["services"], [relay.record(SOURCE.home, "_airplay._tcp", "Living room",
                                                          "192.168.43.29", 7000, raw)])
        rows = {r["type"]: r for r in data["catalog"]}
        self.assertEqual(set(rows), {"_smb._tcp", "_my_thing._udp", "_trim_media._tcp", "_device-info._tcp"})
        self.assertEqual(rows["_smb._tcp"]["txt"], "AA==")
        self.assertNotIn("txtOmitted", rows["_smb._tcp"])
        self.assertEqual(rows["_device-info._tcp"]["port"], 0)
        self.assertEqual(base64.b64decode(rows["_trim_media._tcp"]["txt"]), raw)
        self.assertTrue(rows["_my_thing._udp"]["txtOmitted"])
        self.assertEqual(len(pending), 8)
        self.assertEqual(lib.avahi_service_browser_new.call_count, 6)
        self.assertEqual(lib.avahi_service_resolver_free.call_count, 2)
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
                        self.assertEqual(json.loads(body), dict(version=1, services=[], catalog=[], truncated=False))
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
