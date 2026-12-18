#!/usr/bin/env python3
"""Launch the project's Struis gallery or serve a project-defined screen catalog."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import mimetypes
import os
from pathlib import Path
import re
import socket
import subprocess
from urllib.parse import urlsplit
from urllib.request import urlopen

from compare import PAGE as COMPARE, FILE, read_scenes

GALLERY = (Path(__file__).resolve().parent.parent / "assets" / "gallery.html").read_bytes()
KEY = re.compile(r"[a-zA-Z0-9_-]+")


def local(url):
    parsed = urlsplit(url)
    if (parsed.scheme != "http" or parsed.hostname not in ("127.0.0.1", "localhost")
            or parsed.username is not None or not parsed.port or "\\" in url):
        raise ValueError("開発用の localhost または 127.0.0.1 のURLを指定してください")
    return url


def origin(port):
    return f"http://localhost:{port}"


def running(port):
    if not port:
        return False
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            return True
    except ConnectionRefusedError:
        return False


def existing(port, group=None):
    with urlopen(origin(port) + "/screens", timeout=4) as resp:
        rows = json.load(resp)
    if group:
        if isinstance(rows, dict) and rows.get("group") == group:
            return True
    elif isinstance(rows, list):
        with urlopen(origin(port) + "/", timeout=4) as resp:
            home = resp.read()
        keys = {row.get("key") for row in rows if isinstance(row, dict)}
        if {"on-grade", "on-guardian", "results"} <= keys and b"Struis" in home:
            for device in ("phone", "pad"):
                views = [r for r in rows if r.get("only") in (None, device)]
                print(device, len(views), "screens,", sum(device in v["images"] for v in views), "images")
            return True
    raise ValueError(f"{origin(port)} は別のサービスが使用中です")


def struis(project, port):
    if port == 3324:
        import swiftui
        if swiftui.HOST_FILE.is_file():
            registered = Path(swiftui.HOST_FILE.read_text().strip())
            if (registered/'gallery.json').is_file():
                swiftui.ensure_server()
    if running(port) and existing(port):
        print(origin(port)+"/")
        return
    for p in (port+1,port+2):
        if running(p):
            raise ValueError(f"ポート{p}は使用中です。既存の端末表示を確認してください")
    start = Path("scripts/dev/preview/start.sh")
    root = project.resolve()
    if not (root / start).is_file():
        output = subprocess.check_output(["git", "-C", root, "worktree", "list", "--porcelain"], text=True)
        candidates = [Path(s[9:]) for s in output.splitlines() if s.startswith("worktree ")]
        valid = [p for p in candidates if (p/start).is_file() and (p/"strius.xcodeproj").exists()]
        if not valid:
            raise ValueError("このリポジトリに scripts/dev/preview/start.sh が見つかりません")
        def rank(path):
            script = path/start.parent/"app.js"
            return (script.is_file() and "#compare/" in script.read_text(),
                    (path/"NativeRuntime"/"Vendor").exists())
        root = max(valid, key=rank)
    if not (root/"strius.xcodeproj").exists() or not port or port > 65533:
        raise ValueError("Struisのルートとプレビューポートを確認してください")
    print(root/start, flush=True)
    os.chdir(root)
    os.execve("/bin/bash", ["bash", str(start)], dict(os.environ, STRUIS_PREVIEW_PORT=str(port)))


def identifier(value):
    if not isinstance(value, str) or not KEY.fullmatch(value):
        raise ValueError("画面と端末のキーは半角英数字・ハイフン・下線で指定してください")
    return value


def encoded(value):
    return json.dumps(value, ensure_ascii=False).encode()


class Catalog:
    def __init__(self, filename):
        self.root = filename.resolve().parent
        self.group = hashlib.sha256(str(filename.resolve()).encode()).hexdigest()[:16]
        spec = json.loads(filename.read_text())
        self.name = spec["name"]
        self.devices = spec["devices"]
        self.views = {}
        self.rows = []
        self.bridge = local(spec["bridge"]).rstrip("/") if "bridge" in spec else None
        for d, dev in self.devices.items():
            identifier(d)
            if not dev["label"] or not all(isinstance(dev[k], int) and 0 < dev[k] < 10000 for k in ("width","height")):
                raise ValueError(d)
        keys = set()
        for row in spec["screens"]:
            k = identifier(row["key"])
            if k in keys or not row["group"] or not row["title"] or not row["views"]:
                raise ValueError(k+" の画面定義を確認してください")
            keys.add(k)
            for d, view in row["views"].items():
                if d not in self.devices:
                    raise ValueError(d)
                image = (self.root/view["image"]).resolve()
                image.relative_to(self.root)
                if image.suffix.lower() not in (".jpg",".jpeg",".webp",".png"):
                    raise ValueError(str(image))
                url = local(view["url"]) if "url" in view else None
                if not url and not self.bridge:
                    raise ValueError(k+" の起動先がありません")
                self.views[d,k] = image, url
            self.rows.append(dict(key=k, group=row["group"], title=row["title"], devices=list(row["views"])))
        if not self.rows or not self.name:
            raise ValueError("画面一覧が空です")

    def variants(self, d, k):
        folder = self.root/"variants"/d/k
        if not folder.is_dir() or not folder.resolve().is_relative_to(self.root):
            return []
        return [p for p in sorted(folder.iterdir()) if FILE.fullmatch(p.name) and p.is_file() and not p.is_symlink()]

    def index(self):
        rows = []
        for row in self.rows:
            images, comparisons = {}, []
            for d in row["devices"]:
                k = row["key"]
                image, url = self.views[d,k]
                if image.is_file():
                    images[d] = str(image.stat().st_mtime_ns)
                if {"0","A","B"} <= {p.name[0] for p in self.variants(d,k)}:
                    comparisons.append(d)
            rows.append(dict(row,images=images,comparisons=comparisons))
        return encoded(dict(name=self.name, group=self.group, devices=self.devices, rows=rows,
                            bridge=self.bridge is not None))

    def comparison(self,d,k):
        files = self.variants(d,k)
        if not {"0","A","B"} <= {p.name[0] for p in files}:
            raise ValueError("現行とA・Bを揃えてください")
        variants = read_scenes([(p,) for p in files])[k]
        title = next(r["title"] for r in self.rows if r["key"]==k)
        dev = self.devices[d]
        return encoded(dict(group=f"{self.group}-{d}-{k}", scenes={title:variants},
                            sizes=[f'{dev["width"]}x{dev["height"]}'],
                            seconds=12 if any(p.suffix==".html" for p in files) else 0))


def serve(path, port):
    from urllib.request import Request
    catalog = Catalog(path)
    if catalog.bridge and urlsplit(catalog.bridge).port == port:
        raise ValueError("元のプレビューとは別のポートを指定してください")
    if running(port) and existing(port, catalog.group):
        print(origin(port)+"/")
        return

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def valid(self):
            return self.headers.get("Host") in (f"localhost:{self.server.server_port}", f"127.0.0.1:{self.server.server_port}")

        def send(self, body, kind="application/json"):
            tag = '"' + hashlib.sha256(body).hexdigest() + '"'
            cached = self.command=="GET" and self.headers.get("If-None-Match")==tag
            self.send_response(304 if cached else 200)
            self.send_header("Content-Type",kind)
            self.send_header("Cache-Control","no-cache" if self.command=="GET" else "no-store")
            self.send_header("ETag",tag)
            self.send_header("X-Content-Type-Options","nosniff")
            self.send_header("X-Frame-Options","SAMEORIGIN")
            self.send_header("Content-Length",str(len(body)))
            self.end_headers()
            if not cached:
                self.wfile.write(body)

        def do_GET(self):
            if not self.valid():
                return self.send_error(403)
            target = urlsplit(self.path).path
            if target=="/":
                return self.send(GALLERY,"text/html; charset=utf-8")
            if target=="/screens":
                return self.send(catalog.index())
            bits = target.split("/")
            if len(bits)!=4 or tuple(bits[2:]) not in catalog.views:
                return self.send_error(404)
            _, action, d, k = bits
            if action=="shot":
                image = catalog.views[d,k][0]
                if image.is_file() and image.resolve().is_relative_to(catalog.root):
                    return self.send(image.read_bytes(),mimetypes.guess_type(image.name)[0])
            if action=="compare":
                return self.send(COMPARE,"text/html; charset=utf-8")
            if action=="variants":
                try:
                    return self.send(catalog.comparison(d,k))
                except (ValueError,OSError):
                    return self.send_error(503)
            self.send_error(404)

        def do_POST(self):
            if (not self.valid() or self.headers.get("Origin")!="http://"+self.headers["Host"]
                    or self.headers.get("X-Preview")!="gallery"):
                return self.send_error(403)
            if self.path!="/release":
                bits=self.path.split("/")
                if len(bits)!=4 or bits[1]!="open" or tuple(bits[2:]) not in catalog.views:
                    return self.send_error(404)
                url=catalog.views[tuple(bits[2:])][1]
                if url:
                    return self.send(encoded(dict(url=url, bridge=False)))
            if not catalog.bridge:
                return self.send(b"{}")
            # Forward only an explicitly registered scene or this tab's release.
            tab = self.headers.get("X-Preview-Tab","")
            if not re.fullmatch("[a-zA-Z0-9-]{1,64}", tab):
                return self.send_error(400)
            headers={"Origin":catalog.bridge,"X-Struis":"preview","X-Struis-Tab":catalog.group+tab}
            req=Request(catalog.bridge+self.path,headers=headers,method="POST")
            try:
                with urlopen(req,timeout=65) as response:
                    if response.status==204:
                        self.send_response(204)
                        self.end_headers()
                        return
                    body = json.load(response)
                if self.path=="/release":
                    return self.send(b"{}")
                self.send(encoded(dict(url=local(body["url"]),bridge=True)))
            except (KeyError,ValueError,OSError):
                self.send_error(503)

    with ThreadingHTTPServer(("127.0.0.1",port),Handler) as http:
        print(origin(http.server_port)+"/",flush=True)
        try:
            http.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path",type=Path,nargs="?",default=Path("gallery.json"))
    parser.add_argument("--struis",action="store_true",help="Struis iOSの作業場所から既存の画面一覧を開く")
    parser.add_argument("--port",type=int,default=3324)
    args=parser.parse_args()
    try:
        if args.struis:
            struis(Path.cwd() if args.path==Path("gallery.json") else args.path,args.port)
        else:
            serve(args.path,args.port)
    except (ValueError,OSError,KeyError,TypeError,subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
