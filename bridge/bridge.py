#!/usr/bin/env python3
"""LettList HTTP sync bridge (Python 3 standard library, zero dependencies).

Protocol-compatible with bridge/bin/bridge.dart:
  GET /v1/ping
  GET /v1/library  (Bearer auth, ETag, If-None-Match -> 304)
  PUT /v1/library  (Bearer auth, If-Match -> 204 / 409 / 428)
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
import re
import secrets
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

MAX_BODY = 16 * 1024 * 1024
MAX_RECORDS = 100_000
KEY_PATTERN = re.compile(r"^[!-~]{24,}$")


def make_secret(nbytes: int = 32) -> str:
    return secrets.token_urlsafe(nbytes).rstrip("=")


def validate_records(value: object) -> dict[str, str]:
    if not isinstance(value, dict) or len(value) > MAX_RECORDS:
        raise ValueError("invalid records")
    out: dict[str, str] = {}
    for k, v in value.items():
        if not isinstance(k, str) or not k or len(k) > 512 or not isinstance(v, str):
            raise ValueError("invalid record entry")
        out[k] = v
    return out


class QrPairing:
    TTL = 300

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._offers: dict[str, float] = {}

    def issue(self) -> dict:
        with self._lock:
            now = time.monotonic()
            self._offers = {
                ticket: expiry for ticket, expiry in self._offers.items() if expiry > now
            }
            if len(self._offers) >= 8:
                del self._offers[next(iter(self._offers))]
            token = make_secret()
            self._offers[token] = now + self.TTL
            return {"token": token, "expiresIn": self.TTL}

    def redeem(self, token: str) -> bool:
        with self._lock:
            expires = self._offers.pop(token, 0)
            return expires > time.monotonic()


class LibraryBridge:
    def __init__(self, folder: Path, key: str) -> None:
        self.folder = folder
        self.key = key
        self._data_path = folder / "library.json"
        self._lock = threading.Lock()
        self._records: dict[str, str] = {}
        self._etag: str = f'"{make_secret(12)}"'
        self.qr_pairing = QrPairing()
        self._devices: dict[str, tuple[str, float]] = {}

    def load(self) -> None:
        if not self._data_path.exists():
            return
        raw = json.loads(self._data_path.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            raise ValueError("invalid library.json")
        self._records = validate_records(raw.get("records"))
        etag = raw.get("etag")
        if isinstance(etag, str) and etag:
            self._etag = etag

    def check_auth(self, header: str | None) -> bool:
        if not header or not header.startswith("Bearer "):
            return False
        return hmac.compare_digest(header[7:].encode("utf-8"), self.key.encode("utf-8"))

    def note_device(self, device: str | None, platform: str | None) -> None:
        if not device or not re.fullmatch(r"[a-f0-9]{32}", device) or platform not in ("windows", "android"):
            return
        with self._lock:
            if device not in self._devices and len(self._devices) >= 32:
                del self._devices[min(self._devices, key=lambda identifier: self._devices[identifier][1])]
            self._devices[device] = (platform, time.monotonic())

    def recent_devices(self) -> list[dict[str, str]]:
        with self._lock:
            cutoff = time.monotonic() - 300
            self._devices = {device: entry for device, entry in self._devices.items() if entry[1] > cutoff}
            ordered = sorted(self._devices.items(), key=lambda entry: entry[1][1], reverse=True)
            return [{"id": device, "platform": platform} for device, (platform, _) in ordered]

    def get_snapshot(self, if_none_match: str | None) -> tuple[int, str, dict | None]:
        with self._lock:
            etag = self._etag
            if if_none_match == etag:
                return 304, etag, None
            return 200, etag, {"records": dict(self._records)}

    def put_snapshot(self, expected_etag: str, records: dict[str, str]) -> int:
        with self._lock:
            if expected_etag != self._etag:
                return 409
            revision = f'"{make_secret(12)}"'
            payload = json.dumps({"etag": revision, "records": records}, ensure_ascii=False)
            tmp = self.folder / "library.json.tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                f.write(payload)
                f.flush()
                os.fsync(f.fileno())
            os.replace(tmp, self._data_path)
            self._records = records
            self._etag = revision
            return 204


def make_handler(bridge: LibraryBridge):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args) -> None:
            sys.stdout.write(f"[bridge] {self.address_string()} - {fmt % args}\n")
            sys.stdout.flush()

        def _reply(
            self,
            code: int,
            body: dict | None = None,
            extra_headers: dict[str, str] | None = None,
        ) -> None:
            raw = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else b""
            self.send_response(code)
            self.send_header("Cache-Control", "no-store")
            if extra_headers:
                for k, v in extra_headers.items():
                    self.send_header(k, v)
            if body is not None:
                self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            if raw:
                self.wfile.write(raw)

        def do_GET(self) -> None:
            path = urlsplit(self.path).path
            if path == "/v1/ping":
                self._reply(200, {"service": "lettlist", "version": 1})
                return
            if path not in ("/v1/library", "/v1/devices"):
                self._reply(404)
                return
            if not bridge.check_auth(self.headers.get("Authorization")):
                self._reply(401)
                return
            bridge.note_device(self.headers.get("X-LettList-Device"), self.headers.get("X-LettList-Platform"))
            if path == "/v1/devices":
                self._reply(200, {"devices": bridge.recent_devices()})
                return
            code, etag, payload = bridge.get_snapshot(self.headers.get("If-None-Match"))
            self._reply(code, payload, {"ETag": etag})

        def do_PUT(self) -> None:
            path = urlsplit(self.path).path
            if path != "/v1/library":
                self._reply(404)
                return
            if not bridge.check_auth(self.headers.get("Authorization")):
                self._reply(401)
                return
            expected = self.headers.get("If-Match")
            if expected is None:
                self._reply(428)
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self._reply(400)
                return
            if length < 0 or length > MAX_BODY:
                self._reply(413)
                return
            try:
                raw = self.rfile.read(length)
                data = json.loads(raw.decode("utf-8"))
                if not isinstance(data, dict):
                    self._reply(400)
                    return
                records = validate_records(data.get("records"))
            except (UnicodeDecodeError, json.JSONDecodeError, ValueError):
                self._reply(400)
                return
            try:
                status = bridge.put_snapshot(expected, records)
            except OSError as exc:
                sys.stderr.write(f"[bridge] failed to persist data: {exc}\n")
                sys.stderr.flush()
                self._reply(503)
                return
            self._reply(status)

        def do_POST(self) -> None:
            if not self._handle_qr_pairing(urlsplit(self.path).path):
                self._method_not_allowed()

        def _handle_qr_pairing(self, path: str) -> bool:
            if path not in ("/v1/pair/qr", "/v1/pair/qr/redeem"):
                return False
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                length = -1
            if self.headers.get("Transfer-Encoding") or length < 0 or length > 512:
                self.close_connection = True
                self._reply(400)
                return True
            if path == "/v1/pair/qr":
                if length:
                    self.close_connection = True
                    self._reply(400)
                elif not bridge.check_auth(self.headers.get("Authorization")):
                    self._reply(401)
                else:
                    self._reply(200, bridge.qr_pairing.issue())
                return True
            try:
                data = json.loads(self.rfile.read(length).decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                data = None
            token = data.get("token") if isinstance(data, dict) else None
            if not isinstance(token, str) or not re.fullmatch(r"[A-Za-z0-9_-]{43}", token):
                self._reply(400)
            elif not bridge.qr_pairing.redeem(token):
                self._reply(404)
            else:
                self._reply(200, {"key": bridge.key})
            return True

        def _method_not_allowed(self) -> None:
            path = urlsplit(self.path).path
            if path != "/v1/library":
                self._reply(404)
                return
            self._reply(405, extra_headers={"Allow": "GET, PUT"})

        do_DELETE = _method_not_allowed
        do_PATCH = _method_not_allowed

    return Handler


def main() -> int:
    parser = argparse.ArgumentParser(description="LettList HTTP sync bridge")
    parser.add_argument("--host", default=os.environ.get("LETTLIST_BRIDGE_HOST", "0.0.0.0"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("LETTLIST_BRIDGE_PORT", "4535")))
    parser.add_argument("--data-dir", default=os.environ.get("LETTLIST_BRIDGE_DATA"))
    args = parser.parse_args()

    if args.data_dir:
        folder = Path(args.data_dir)
    else:
        xdg = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local" / "share")
        folder = Path(xdg) / "LettListBridge"
    folder.mkdir(parents=True, exist_ok=True)

    key_file = folder / "bridge-key.txt"
    env_key = os.environ.get("LETTLIST_BRIDGE_KEY")
    key = env_key.strip() if env_key else None
    display_key = key is None
    if key is None and key_file.exists():
        key = key_file.read_text(encoding="utf-8").strip()
    if not key:
        key = make_secret()
        key_file.write_text(key + "\n", encoding="utf-8")
    if not KEY_PATTERN.match(key):
        sys.stderr.write("Bridge key must be at least 24 printable ASCII characters without spaces.\n")
        return 1

    bridge = LibraryBridge(folder, key)
    bridge.load()

    ThreadingHTTPServer.allow_reuse_address = True
    server = ThreadingHTTPServer((args.host, args.port), make_handler(bridge))
    print(f"LettList Bridge (Python) listening on http://{args.host}:{args.port}", flush=True)
    print(f"Data directory: {folder}", flush=True)
    if display_key:
        print(f"Key: {key}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
