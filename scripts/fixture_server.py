#!/usr/bin/env python3
"""Loopback-only synthetic backend, never connects to peers or external hosts."""
import base64
import http.server
import json
import threading
import time
from pathlib import Path
import sys
import urllib.parse

root = Path(__file__).resolve().parent.parent
fixtures = root / "Tests/TortureCoreTests/Fixtures"
status = (fixtures / "status.json").read_bytes()
actions = []
actions_lock = threading.Lock()
auth = "Basic " + base64.b64encode(b"fixture:fixture-only").decode()


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def handle(self):
        try:
            super().handle()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *_):
        pass  # Never dump request URLs or headers.

    def send(self, code, data=b"", kind="application/json", **headers):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        for name, value in headers.items():
            self.send_header(name.replace("_", "-"), value)
        self.end_headers()
        if self.command != "HEAD":
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        query = urllib.parse.parse_qs(url.query)
        jackett = "/proxy/api/v2.0/indexers/"
        if url.path.startswith(jackett):
            assert query.get("apikey") == ["fixture-key"]
            if url.path == jackett + "all/results/torznab/api" and query.get("t") == ["indexers"]:
                assert query.get("configured") == ["true"]
                return self.send(200, b'<indexers><indexer id="ready" configured="true"/><indexer id="unavailable" configured="true"/><indexer id="skip" configured="false"/></indexers>', "application/xml")
            assert query.get("q") == ["fixture"]
            if url.path == jackett + "ready/results/torznab/api":
                return self.send(200, (fixtures / "releases.xml").read_bytes(), "application/rss+xml")
            if url.path == jackett + "unavailable/results/torznab/api":
                return self.send(503)
            return self.send(400)
        if url.path == "/torznab/api":
            assert query.get("apikey") == ["fixture-key"]
            assert query.get("t") == ["search"]
            assert "Authorization" not in self.headers
            xml = (fixtures / "releases.xml").read_text()
            # Second item exercises .torrent fetch + multipart upload instead of magnet.
            xml = xml.replace('url="magnet:?xt=urn:btih:0000000000000000000000000000000000000000"',
                              f'url="http://127.0.0.1:{self.server.server_port}/fixture.torrent"')
            return self.send(200, xml.encode(), "application/rss+xml")
        if url.path == "/fixture.torrent":
            assert "Authorization" not in self.headers
            return self.send(200, b"d4:infodee", "application/x-bittorrent")
        if url.path == "/redirect-api":
            return self.send(302, Location="/torznab/api")
        if url.path == "/redirect-torrent":
            return self.send(302, Location="/fixture.torrent")
        if url.path == "/cross-origin":
            return self.send(302, Location="https://example.invalid/never-fetch")
        if url.path == "/unauthorized":
            return self.send(401, b"private-server-detail fixture-key")
        if url.path == "/malformed":
            return self.send(200, b"<html>private-server-detail</html>")
        if url.path == "/oversize":
            self.send_response(200)
            self.send_header("Content-Length", str(9 * 1024 * 1024))
            self.end_headers()
            self.wfile.write(b"x")
            self.wfile.flush()
            self.close_connection = True
            return
        if url.path == "/audit":
            with actions_lock:
                return self.send(200, json.dumps(actions).encode())
        if url.path == "/fixture.mkv" or url.path.endswith("/stream"):
            if url.path.endswith("/stream"):
                assert query.get("index") == ["3"], "Watch must use largest playable file's server ID"
                assert "save" not in query

            if self.headers.get("Authorization") != auth:
                return self.send(401, WWW_Authenticate='Basic realm="fixture"')
            media = (root / ".build/smoke/fixture.mkv").read_bytes()
            start, end = 0, len(media) - 1
            if self.headers.get("Range", "").startswith("bytes="):
                first, last = self.headers["Range"][6:].split("-", 1)
                start = int(first or 0)
                if start >= len(media):
                    return self.send(416, Content_Range=f"bytes */{len(media)}")
                end = min(int(last) if last else end, end)
                return self.send(206, media[start:end + 1], "video/x-matroska", Accept_Ranges="bytes", Content_Range=f"bytes {start}-{end}/{len(media)}")
            return self.send(200, media, "video/x-matroska", Accept_Ranges="bytes")
        self.send(404)

    def do_POST(self):
        if self.headers.get("Authorization") != auth:
            return self.send(401)
        data = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.path.endswith("/torrents"):
            body = json.loads(data)
            with actions_lock:
                actions.append({"path": self.path, "action": body["action"]})
            assert body["action"] in ("list", "add", "get"), "No destructive mutation is allowed"
            if body["action"] == "list":
                if self.path == "/bad-list/torrents":
                    return self.send(200, b'[{"hash":"invalid"}]')
                if self.path == "/unavailable-list/torrents":
                    return self.send(503)
                if self.path == "/existing/torrents":
                    return self.send(200, b"[" + status + b"]")
                return self.send(200, b"[]")
            if body["action"] == "add":
                assert body["link"].startswith("magnet:")
                assert body["save_to_db"] is False
                if self.path == "/slow-add/torrents":
                    time.sleep(1)
                if self.path == "/failed-add/torrents":
                    return self.send(503)
            assert b"fixture-key" not in data
            if self.path == "/metadata/torrents":
                pending = json.loads(status)
                pending["file_stats"] = []
                return self.send(200, json.dumps(pending).encode())
            return self.send(200, status)
        if self.path == "/torrent/upload":
            assert b'name="file"; filename="release.torrent"' in data
            assert b"d4:infodee" in data
            assert b'name="save"' not in data
            assert b"fixture-key" not in data
            return self.send(200, status)
        self.send(404)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
Path(sys.argv[1]).write_text(f"http://127.0.0.1:{server.server_port}")
server.serve_forever()
