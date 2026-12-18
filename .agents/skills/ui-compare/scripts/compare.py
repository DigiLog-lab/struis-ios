#!/usr/bin/env python3
"""Serve only local, self-contained UI comparison inputs, without running an app."""
import argparse
import base64
from functools import lru_cache
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re

PAGE = (Path(__file__).resolve().parent.parent / "assets" / "compare.html").read_bytes()
FILE = re.compile(r"(0|[A-Z])-(.+)\.(html|png|jpg|jpeg|webp)")
MIME = {"png": "png", "jpg": "jpeg", "jpeg": "jpeg", "webp": "webp"}


def inputs(root):
    for folder in sorted(root.iterdir()):
        if folder.name.startswith(".") or folder.is_symlink() or not folder.is_dir():
            continue
        for path in sorted(folder.iterdir()):
            if FILE.fullmatch(path.name) and not path.is_symlink() and path.is_file():
                stat = path.stat()
                yield path, stat.st_mtime_ns, stat.st_size, stat.st_ino


def read_scenes(files):
    scenes = {}
    for path, *_ in files:
        folder = path.parent
        variants = scenes.setdefault(folder.name, {})
        m = FILE.fullmatch(path.name)
        key, label, ext = m.groups()
        if key in variants:
            raise ValueError(f"{folder.name} で「{key}」が重複しています")
        contents = path.read_bytes()
        if not contents.strip():
            raise ValueError(f"{path.name} が空です")
        if ext == "html":
            html = contents.decode("utf-8")
        else:
            src = "data:image/" + MIME[ext] + ";base64," + base64.b64encode(contents).decode("ascii")
            html = f'<img alt="" style="display:block;width:100%;height:100%;object-fit:contain" src="{src}">'
        variants[key] = dict(id=key, name=label, html=html,
                             rev=hashlib.sha256(contents).hexdigest()[:20])
    for name, variants in scenes.items():
        if "0" not in variants or len(variants) < 2:
            raise ValueError(f"{name} に現行と案を揃えてください")
        scenes[name] = list(variants.values())
    if not scenes:
        raise ValueError("場面別のフォルダに 0-現行 と A 以降の案を用意してください")
    return scenes


def serve(root, sizes, seconds, port):
    group = hashlib.sha256(str(root).encode()).hexdigest()[:16]

    @lru_cache(maxsize=1)
    def encode(files):
        body = json.dumps(dict(group=group, scenes=read_scenes(files), sizes=sizes,
                               seconds=seconds), ensure_ascii=False).encode()
        return body, '"' + hashlib.sha256(body).hexdigest() + '"'

    def data():
        # Do not read or encode every screenshot on each unchanged poll.
        return encode(tuple(inputs(root)))

    data()  # Catch incomplete inputs before printing a URL.

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            host = self.headers.get("Host", "")
            if host not in {f"{h}:{self.server.server_port}" for h in ("127.0.0.1", "localhost")}:
                self.send_error(403)
                return
            if self.path == "/":
                body, kind = PAGE, "text/html"
                tag = '"' + hashlib.sha256(body).hexdigest() + '"'
            elif self.path == "/scenes":
                try:
                    (body, tag), kind = data(), "application/json"
                except (OSError, ValueError):
                    self.send_error(503)
                    return
            else:
                self.send_error(404)
                return
            unchanged = self.headers.get("If-None-Match") == tag
            self.send_response(304 if unchanged else 200)
            self.send_header("Content-Type", kind + "; charset=utf-8")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("ETag", tag)
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Cross-Origin-Resource-Policy", "same-origin")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if not unchanged:
                self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", port), Handler) as server:
        print(f"http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path, help="場面別フォルダの親")
    parser.add_argument("--size", action="append", help="幅x高さ。複数指定可")
    parser.add_argument("--seconds", type=int, default=0, help="同期再生の秒数。省略時は静止画の比較")
    parser.add_argument("--port", type=int, default=0, help="省略時は空きポート")
    args = parser.parse_args()
    sizes = args.size or ["402x874"]
    if any(not re.fullmatch("[1-9][0-9]{1,3}x[1-9][0-9]{1,3}", size) for size in sizes):
        parser.error("--size は 402x874 のように指定してください")
    if args.seconds < 0 or not 0 <= args.port <= 65535:
        parser.error("秒数またはポート番号が範囲外です")
    try:
        serve(args.root.resolve(), sizes, args.seconds, args.port)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
