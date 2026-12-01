#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Медиа-сервер SSD для Flint 4 (AdGuard Home Manager v3.3).

Зачем отдельный сервер: uhttpd этой прошивки не отдаёт HTTP_RANGE в CGI и не
умеет 206 Partial Content, поэтому AVPlayer на iPhone не мог перематывать.
Здесь Range, Accept-Ranges и 206 работают как положено, а файл читается с SSD
чанками по 256 КБ — без копирования в память целиком.

Что отдаётся:
  GET/HEAD /media/<путь внутри SSD>       — файл с поддержкой Range
  GET      /media/ping                    — «жив ли», версия и корень
Только чтение, только белый список расширений, без листинга папок.
Если существует /root/ghm/media_token, нужен ?t=<токен> или X-Media-Token.
"""
import hmac
import os
import re
import socket
import socketserver
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

ROOT = "/tmp/mountd/disk1_part1"
PORT = int(os.environ.get("MEDIA_PORT", "8090"))
VERSION = "3.3"
TOKEN_FILE = "/root/ghm/media_token"
CHUNK = 256 * 1024
MAX_CONNECTIONS = 12

MIME = {
    "flac": "audio/flac", "alac": "audio/x-alac", "m4a": "audio/mp4",
    "aac": "audio/aac", "mp3": "audio/mpeg", "wav": "audio/wav",
    "aif": "audio/aiff", "aiff": "audio/aiff", "ogg": "audio/ogg",
    "opus": "audio/opus", "wma": "audio/x-ms-wma",
    "mp4": "video/mp4", "m4v": "video/x-m4v", "mov": "video/quicktime",
    "mkv": "video/x-matroska", "avi": "video/x-msvideo", "ts": "video/mp2t",
    "wmv": "video/x-ms-wmv", "webm": "video/webm", "m2ts": "video/mp2t",
    "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png",
    "webp": "image/webp", "gif": "image/gif", "heic": "image/heic",
    "lrc": "text/plain; charset=utf-8", "txt": "text/plain; charset=utf-8",
    "vtt": "text/vtt; charset=utf-8", "srt": "text/plain; charset=utf-8",
    "json": "application/json; charset=utf-8",
}
ALLOWED_EXT = set(MIME)
BLOCKED_DIRS = {".git", "backups", ".agh_logs"}
_lock = threading.BoundedSemaphore(MAX_CONNECTIONS)


def media_token():
    try:
        with open(TOKEN_FILE, "r", encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def safe_file(rel):
    """Только обычный файл внутри SSD, без .., симлинков наружу и dot-файлов."""
    if not rel or "\x00" in rel:
        return None
    rel = rel.strip().lstrip("/")
    if ".." in rel.split("/"):
        return None
    parts = [p for p in rel.split("/") if p]
    if any(p.startswith(".") for p in parts):
        return None
    if any(p in BLOCKED_DIRS for p in parts[:-1]):
        return None
    full = os.path.join(ROOT, rel)
    real = os.path.realpath(full)
    if not (real == ROOT or real.startswith(ROOT + "/")):
        return None
    if not os.path.isfile(real):
        return None
    ext = os.path.splitext(real)[1].lower().lstrip(".")
    if ext not in ALLOWED_EXT:
        return None
    return real


def parse_range(header, size):
    """bytes=0-1023 | bytes=1024- | bytes=-2048 → (start, end, is_partial)."""
    if not header:
        return 0, max(0, size - 1), False
    text = str(header).strip()
    if not text.lower().startswith("bytes="):
        return None
    spec = text[6:].split(",")[0].strip()
    if "-" not in spec:
        return None
    left, _, right = spec.partition("-")
    left, right = left.strip(), right.strip()
    if not left:
        if not right.isdigit():
            return None
        length = int(right)
        if length <= 0:
            return None
        return max(0, size - length), size - 1, True
    if not left.isdigit():
        return None
    start = int(left)
    end = int(right) if right.isdigit() else size - 1
    if start >= size or end < start:
        return None
    return start, min(end, size - 1), True


class Handler(BaseHTTPRequestHandler):
    server_version = "AGHMedia/" + VERSION
    sys_version = ""
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):  # без спама в syslog
        pass

    # --- helpers -------------------------------------------------------
    def _deny(self, code, text):
        body = (text + "\n").encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def _authorized(self, query):
        expected = media_token()
        if not expected:
            return True
        given = (query.get("t", [""])[0]
                 or self.headers.get("X-Media-Token", "")
                 or "")
        return bool(given) and hmac.compare_digest(str(given), expected)

    def _target(self):
        parsed = urllib.parse.urlsplit(self.path)
        query = urllib.parse.parse_qs(parsed.query)
        raw = urllib.parse.unquote(parsed.path)
        if raw == "/media/ping" or raw == "/ping":
            return "ping", query, None
        if raw.startswith("/media/"):
            raw = raw[len("/media/"):]
        else:
            raw = raw.lstrip("/")
        return "file", query, raw

    # --- requests ------------------------------------------------------
    def do_HEAD(self):
        self._serve(head=True)

    def do_GET(self):
        self._serve(head=False)

    def _serve(self, head):
        if not _lock.acquire(blocking=False):
            self._deny(503, "too many connections")
            return
        try:
            kind, query, rel = self._target()
            if kind == "ping":
                body = ('{"ok":true,"version":"%s"}' % VERSION).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                if not head:
                    self.wfile.write(body)
                return
            if not self._authorized(query):
                self._deny(401, "token required")
                return
            path = safe_file(rel)
            if not path:
                self._deny(404, "not found or not a media file")
                return
            size = os.path.getsize(path)
            parsed = parse_range(self.headers.get("Range", ""), size)
            if parsed is None:
                self.send_response(416)
                self.send_header("Content-Type", "text/plain; charset=utf-8")
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("Content-Range", "bytes */%d" % size)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            start, end, partial = parsed
            length = max(0, end - start + 1)
            ext = os.path.splitext(path)[1].lower().lstrip(".")
            self.send_response(206 if partial else 200)
            self.send_header("Content-Type", MIME.get(ext, "application/octet-stream"))
            self.send_header("Content-Length", str(length))
            self.send_header("Accept-Ranges", "bytes")
            if partial:
                self.send_header("Content-Range", "bytes %d-%d/%d" % (start, end, size))
            self.send_header("Cache-Control", "no-store")
            self.send_header("ETag", '"%d-%d"' % (int(os.path.getmtime(path)), size))
            self.end_headers()
            if head or length <= 0:
                return
            sent = 0
            with open(path, "rb") as f:
                f.seek(start)
                remaining = length
                while remaining > 0:
                    chunk = f.read(min(CHUNK, remaining))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remaining -= len(chunk)
                    sent += len(chunk)
            return
        except (BrokenPipeError, ConnectionResetError):
            return
        except Exception as e:  # noqa: BLE001
            try:
                self._deny(500, "error: %s" % type(e).__name__)
            except Exception:  # noqa: BLE001
                pass
        finally:
            try:
                _lock.release()
            except ValueError:
                pass


class Server(socketserver.ThreadingMixIn, HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    if not os.path.isdir(ROOT):
        sys.stderr.write("SSD not mounted at %s\n" % ROOT)
    server = Server(("0.0.0.0", PORT), Handler)
    sys.stderr.write("AGH media server %s on :%d, root %s\n" % (VERSION, PORT, ROOT))
    sys.stderr.flush()
    try:
        server.serve_forever(poll_interval=1.0)
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
