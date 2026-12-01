#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Медиа-сервер SSD для Flint 4 (AdGuard Home Manager v3.3.1).

Зачем отдельный сервер: uhttpd этой прошивки не отдаёт HTTP_RANGE в CGI и не
умеет 206 Partial Content, поэтому AVPlayer на iPhone не мог перематывать.
Здесь Range, Accept-Ranges и 206 работают как положено, а файл читается с SSD
чанками по 256 КБ — без копирования в память целиком.

Что отдаётся:
  GET/HEAD /media/<путь внутри SSD>  — файл с поддержкой Range
  GET      /cover/<путь к треку>     — вшитая обложка (FLAC PICTURE, ID3 APIC, MP4 covr)
  GET      /meta/<путь к треку>      — JSON: title, artist, album, lyrics, has_cover
  GET      /media/ping               — «жив ли», версия и корень
Только чтение, только белый список расширений, без листинга папок.
Если существует /root/ghm/media_token, нужен ?t=<токен> или X-Media-Token.
"""
import hmac
import json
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
PORT = int(os.environ.get("MEDIA_PORT", "8095"))
VERSION = "3.3.1"
TOKEN_FILE = "/root/ghm/media_token"
CHUNK = 256 * 1024
MAX_CONNECTIONS = 12
MAX_TAG_BYTES = 16 * 1024 * 1024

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
COVER_NAMES = ("cover.jpg", "cover.jpeg", "cover.png", "folder.jpg",
               "folder.jpeg", "folder.png", "front.jpg", "front.png",
               "album.jpg", "albumart.jpg", "albumartsmall.jpg")
_lock = threading.BoundedSemaphore(MAX_CONNECTIONS)
_cover_cache = {}
_meta_cache = {}
_cache_guard = threading.Lock()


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


# ---------------------------------------------------------------------------
# Теги: обложка и тексты прямо из файла (чистый stdlib, без mutagen)
# ---------------------------------------------------------------------------

def _u32be(raw):
    return int.from_bytes(raw[:4], "big") if len(raw) >= 4 else 0


def _syncsafe(raw):
    value = 0
    for byte in raw[:4]:
        value = (value << 7) | (byte & 0x7F)
    return value


def _decode_text(raw, encoding=3):
    """ID3-кодировка: 0 latin1, 1 utf-16 с BOM, 2 utf-16be, 3 utf-8."""
    if encoding == 0:
        return raw.decode("latin-1", "replace")
    if encoding == 1:
        try:
            return raw.decode("utf-16", "replace")
        except Exception:  # noqa: BLE001
            return raw.decode("latin-1", "replace")
    if encoding == 2:
        return raw.decode("utf-16-be", "replace")
    return raw.decode("utf-8", "replace")


def _split_terminated(raw, encoding, start=0):
    """Возвращает (строка, смещение после нулевого терминатора)."""
    if encoding in (1, 2):
        i = start
        while i + 1 < len(raw):
            if raw[i] == 0 and raw[i + 1] == 0:
                return _decode_text(raw[start:i], encoding), i + 2
            i += 2
        return _decode_text(raw[start:], encoding), len(raw)
    i = start
    while i < len(raw):
        if raw[i] == 0:
            return _decode_text(raw[start:i], encoding), i + 1
        i += 1
    return _decode_text(raw[start:], encoding), len(raw)


def flac_tag_bytes(path):
    """Блоки PICTURE (6) и VORBIS_COMMENT (4) файла FLAC."""
    pictures = []
    comments = {}
    with open(path, "rb") as f:
        if f.read(4) != b"fLaC":
            return pictures, comments
        while True:
            header = f.read(4)
            if len(header) < 4:
                break
            last = header[0] & 0x80
            block_type = header[0] & 0x7F
            length = int.from_bytes(header[1:4], "big")
            if length < 0 or length > MAX_TAG_BYTES:
                break
            if block_type == 4:
                raw = f.read(length)
                comments = parse_vorbis_comment(raw)
            elif block_type == 6:
                raw = f.read(length)
                parsed = parse_flac_picture(raw)
                if parsed:
                    pictures.append(parsed)
            else:
                f.seek(length, 1)
            if last:
                break
    return pictures, comments


def parse_flac_picture(raw):
    """PICTURE: type(4) mimeLen(4) mime descLen(4) desc w(4) h(4) depth(4) colors(4) data."""
    if len(raw) < 32:
        return None
    pos = 0
    _kind = _u32be(raw[pos:pos + 4]); pos += 4
    mime_len = _u32be(raw[pos:pos + 4]); pos += 4
    mime = raw[pos:pos + mime_len].decode("ascii", "replace").lower(); pos += mime_len
    desc_len = _u32be(raw[pos:pos + 4]); pos += 4
    pos += desc_len
    if pos + 16 > len(raw):
        return None
    width = _u32be(raw[pos:pos + 4]); pos += 4
    height = _u32be(raw[pos:pos + 4]); pos += 4
    depth = _u32be(raw[pos:pos + 4]); pos += 4
    pos += 4  # colors
    data = raw[pos:]
    if not data:
        return None
    return {"mime": image_mime(mime, data), "data": data,
            "width": width, "height": height, "depth": depth}


def parse_vorbis_comment(raw):
    """VENDOR_LEN vendor COMMENT_COUNT [LEN "KEY=VALUE"]*"""
    result = {}
    if len(raw) < 8:
        return result
    pos = 0
    vendor_len = int.from_bytes(raw[pos:pos + 4], "little"); pos += 4
    pos += vendor_len
    if pos + 4 > len(raw):
        return result
    count = int.from_bytes(raw[pos:pos + 4], "little"); pos += 4
    for _ in range(min(count, 400)):
        if pos + 4 > len(raw):
            break
        size = int.from_bytes(raw[pos:pos + 4], "little"); pos += 4
        if size <= 0 or pos + size > len(raw):
            break
        item = raw[pos:pos + size].decode("utf-8", "replace"); pos += size
        key, _, value = item.partition("=")
        key = key.strip().upper()
        if key and value and key not in result:
            result[key] = value
    return result


def mp3_tag_bytes(path):
    """ID3v2.3/2.4: APIC (обложка), USLT/TXXX/COMM (текст), TIT2/TPE1/TALB."""
    pictures = []
    comments = {}
    with open(path, "rb") as f:
        header = f.read(10)
        if len(header) < 10 or header[:3] != b"ID3":
            return pictures, comments
        major = header[3]
        flags = header[5]
        size = _syncsafe(header[6:10])
        if size <= 0 or size > MAX_TAG_BYTES:
            return pictures, comments
        tag = f.read(size)
    if flags & 0x80:  # unsynchronisation на весь тег
        tag = tag.replace(b"\xff\x00", b"\xff")
    pos = 0
    if flags & 0x40 and len(tag) >= 4:  # extended header
        if major == 4:
            pos = _syncsafe(tag[0:4])
        else:
            pos = 4 + int.from_bytes(tag[0:4], "big")
    while pos + 10 <= len(tag):
        frame_id = tag[pos:pos + 4]
        if not re.match(rb"^[A-Z0-9]{4}$", frame_id):
            break
        if major == 4:
            frame_size = _syncsafe(tag[pos + 4:pos + 8])
        else:
            frame_size = int.from_bytes(tag[pos + 4:pos + 8], "big")
        pos += 10
        if frame_size <= 0 or pos + frame_size > len(tag):
            break
        body = tag[pos:pos + frame_size]
        pos += frame_size
        name = frame_id.decode("ascii")
        if name == "APIC":
            picture = parse_apic(body)
            if picture:
                pictures.append(picture)
        elif name == "USLT":
            lyric = parse_uslt(body)
            if lyric:
                comments.setdefault("LYRICS", lyric)
        elif name in ("TIT2", "TPE1", "TALB"):
            if body:
                encoding = body[0]
                text, _ = _split_terminated(body, encoding, 1)
                key = {"TIT2": "TITLE", "TPE1": "ARTIST", "TALB": "ALBUM"}[name]
                comments.setdefault(key, text.strip())
        elif name == "TXXX":
            if body:
                encoding = body[0]
                desc, offset = _split_terminated(body, encoding, 1)
                value, _ = _split_terminated(body, encoding, offset)
                if desc.strip().upper() in ("LYRICS", "UNSYNCEDLYRICS", "UNSYNCED LYRICS"):
                    comments.setdefault("LYRICS", value.strip())
    return pictures, comments


def parse_apic(body):
    if len(body) < 4:
        return None
    encoding = body[0]
    pos = 1
    end = body.find(b"\x00", pos)
    if end < 0:
        return None
    mime = body[pos:end].decode("latin-1", "replace").lower()
    pos = end + 1
    if pos >= len(body):
        return None
    pos += 1  # picture type
    _, pos = _split_terminated(body, encoding, pos)
    data = body[pos:]
    if not data:
        return None
    return {"mime": image_mime(mime, data), "data": data,
            "width": 0, "height": 0, "depth": 0}


def parse_uslt(body):
    if len(body) < 4:
        return None
    encoding = body[0]
    pos = 4  # encoding + language
    _, pos = _split_terminated(body, encoding, pos)  # descriptor
    text, _ = _split_terminated(body, encoding, pos)
    return text.strip() or None


def image_mime(declared, data):
    if data[:2] == b"\xff\xd8":
        return "image/jpeg"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:4] == b"GIF8":
        return "image/gif"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if declared in ("image/jpeg", "image/jpg", "image/png", "image/gif", "image/webp"):
        return "image/jpeg" if declared == "image/jpg" else declared
    return "image/jpeg"


# --- MP4 / M4A -------------------------------------------------------------

def _atoms(f, start, end):
    pos = start
    while pos + 8 <= end:
        f.seek(pos)
        header = f.read(8)
        if len(header) < 8:
            return
        size = int.from_bytes(header[0:4], "big")
        kind = header[4:8]
        header_len = 8
        if size == 1:
            large = f.read(8)
            if len(large) < 8:
                return
            size = int.from_bytes(large, "big")
            header_len = 16
        elif size == 0:
            size = end - pos
        if size < header_len:
            return
        yield kind, pos + header_len, pos + size
        pos += size


def _find_atom(f, start, end, path):
    if not path:
        return None
    for kind, body_start, body_end in _atoms(f, start, end):
        if kind == path[0]:
            if len(path) == 1:
                return (body_start, body_end)
            inner_start = body_start
            if kind == b"meta":  # full box: 4 байта version/flags перед детьми
                inner_start += 4
            found = _find_atom(f, inner_start, body_end, path[1:])
            if found:
                return found
    return None


def mp4_tag_bytes(path):
    pictures = []
    comments = {}
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        ilst = (_find_atom(f, 0, size, [b"moov", b"udta", b"meta", b"ilst"])
                or _find_atom(f, 0, size, [b"moov", b"meta", b"ilst"]))
        if not ilst:
            return pictures, comments
        start, end = ilst
        for kind, data_start, data_end in _atoms(f, start, end):
            if kind in (b"\xa9nam", b"\xa9ART", b"\xa9alb", b"\xa9lyr", b"covr"):
                f.seek(data_start)
                block = f.read(min(data_end - data_start, MAX_TAG_BYTES))
                payload = _mp4_data_payload(block)
                if payload is None:
                    continue
                if kind == b"covr":
                    pictures.append({"mime": image_mime("", payload), "data": payload,
                                     "width": 0, "height": 0, "depth": 0})
                else:
                    text = payload.decode("utf-8", "replace").strip()
                    key = {b"\xa9nam": "TITLE", b"\xa9ART": "ARTIST",
                           b"\xa9alb": "ALBUM", b"\xa9lyr": "LYRICS"}[kind]
                    if text:
                        comments.setdefault(key, text)
    return pictures, comments


def _mp4_data_payload(block):
    """Из блока метаданных достаёт содержимое первого атома 'data'."""
    pos = 0
    while pos + 8 <= len(block):
        size = int.from_bytes(block[pos:pos + 4], "big")
        kind = block[pos + 4:pos + 8]
        if size < 8:
            return None
        body = block[pos + 8:pos + size]
        if kind == b"data" and len(body) > 8:
            return body[8:]
        pos += size
    return None


def read_tags(path):
    ext = os.path.splitext(path)[1].lower().lstrip(".")
    try:
        if ext == "flac":
            return flac_tag_bytes(path)
        if ext in ("mp3", "aac"):
            return mp3_tag_bytes(path)
        if ext in ("m4a", "alac", "mp4", "m4v", "mov"):
            return mp4_tag_bytes(path)
    except (OSError, MemoryError):
        return [], {}
    return [], {}


def folder_cover(path):
    folder = os.path.dirname(path)
    try:
        names = os.listdir(folder)
    except OSError:
        return None
    lowered = {name.lower(): name for name in names}
    for candidate in COVER_NAMES:
        real = lowered.get(candidate)
        if not real:
            continue
        full = os.path.join(folder, real)
        try:
            if os.path.getsize(full) > 12 * 1024 * 1024:
                continue
            with open(full, "rb") as f:
                data = f.read()
        except OSError:
            continue
        if data:
            return {"mime": image_mime("", data), "data": data,
                    "width": 0, "height": 0, "depth": 0}
    return None


def cover_for(path):
    stat = os.stat(path)
    key = (path, stat.st_mtime, stat.st_size)
    with _cache_guard:
        for cached_key, value in _cover_cache.items():
            if cached_key[0] == path and cached_key[1:] == key[1:]:
                return value
    pictures, _ = read_tags(path)
    chosen = None
    if pictures:
        pictures.sort(key=lambda p: p["width"] * p["height"], reverse=True)
        chosen = pictures[0]
    if not chosen:
        chosen = folder_cover(path)
    with _cache_guard:
        if len(_cover_cache) > 48:
            _cover_cache.clear()
        _cover_cache[key] = chosen
    return chosen


def meta_for(path):
    stat = os.stat(path)
    key = (path, stat.st_mtime, stat.st_size)
    with _cache_guard:
        for cached_key, value in _meta_cache.items():
            if cached_key[0] == path and cached_key[1:] == key[1:]:
                return value
    pictures, tags = read_tags(path)
    def pick(*names):
        for name in names:
            value = tags.get(name)
            if value:
                return value.strip()
        return ""
    meta = {
        "title": pick("TITLE", "TIT2"),
        "artist": pick("ARTIST", "ALBUMARTIST", "TPE1"),
        "album": pick("ALBUM", "TALB"),
        "lyrics": pick("LYRICS", "UNSYNCEDLYRICS", "UNSYNCED LYRICS", "USLT"),
        "has_cover": bool(pictures),
        "path": os.path.relpath(path, ROOT),
        "size": stat.st_size,
    }
    with _cache_guard:
        if len(_meta_cache) > 64:
            _meta_cache.clear()
        _meta_cache[key] = meta
    return meta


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
        for prefix, kind in (("/media/", "file"), ("/cover/", "cover"), ("/meta/", "meta")):
            if raw.startswith(prefix):
                return kind, query, raw[len(prefix):]
        return "file", query, raw.lstrip("/")

    # --- requests ------------------------------------------------------
    def do_HEAD(self):
        self._serve(head=True)

    def do_GET(self):
        self._serve(head=False)

    def _json(self, payload, head, cache=False):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "max-age=600" if cache else "no-store")
        self.end_headers()
        if not head:
            self.wfile.write(body)

    def _image(self, picture, head):
        data = picture["data"]
        self.send_response(200)
        self.send_header("Content-Type", picture["mime"])
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "max-age=86400")
        self.end_headers()
        if not head:
            self.wfile.write(data)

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
            if kind == "cover":
                picture = cover_for(path)
                if not picture:
                    self._deny(404, "no embedded cover")
                    return
                self._image(picture, head)
                return
            if kind == "meta":
                self._json(meta_for(path), head, cache=True)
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
            with open(path, "rb") as f:
                f.seek(start)
                remaining = length
                while remaining > 0:
                    chunk = f.read(min(CHUNK, remaining))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remaining -= len(chunk)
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
