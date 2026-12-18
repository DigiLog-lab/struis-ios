#!/usr/bin/env python3
"""Publish selected Xcode preview PNGs locally. No writes to simulator thumbnails."""
import argparse
import hashlib
import fcntl
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import time
from urllib.request import urlopen
from urllib.error import URLError

PORT = 3327
HOST = f'127.0.0.1:{PORT}'
ORIGINS = ('http://localhost:3324', 'http://127.0.0.1:3324')
ROOT = Path(os.environ.get('STRUIS_PREVIEW_CACHE', Path.home() / 'Library/Caches/StruisPreview')) / 'swiftui'
SCENE = r'(phone|pad)/([A-Za-z0-9_-]+)'
SLOTS = ('base', 'A', 'B')
SIGNATURE = b'Struis SwiftUI 2'


def versions(folder):
    return {slot: str(p.stat().st_mtime_ns) for slot in SLOTS
            if (p := folder / (slot + '.png')).is_file()}


HOST_FILE = ROOT / 'project.txt'
RENDER_LOCK = threading.Lock()


def host():
    path = Path(HOST_FILE.read_text().strip())
    if not (path/'gallery.json').is_file():
        raise ValueError('Generate the gallery host again')
    return path


def registered():
    if not HOST_FILE.is_file():
        return []
    scenes = json.loads((host()/'gallery.json').read_text())['screens']
    return [d+'/'+key for key,scene in scenes.items() for d in scene['routes']]


def image_path(folder,slot):
    file = folder/(slot+'.png')
    if slot == 'base' and not file.is_file():
        return ROOT.parent / folder.parent.name / (folder.name+'.jpg')
    return file


def display_versions(folder):
    return {slot:str(p.stat().st_mtime_ns) for slot in SLOTS if (p := image_path(folder,slot)).is_file()}


def draw(device,key,slot):
    from swiftui_render import render
    with (ROOT/'render.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        img = render(host(),device,key)
        publish(argparse.Namespace(device=device, slot=slot, image=img), ROOT/device/key)


def register(path):
    path = path.resolve()
    items = json.loads((path/'gallery.json').read_text())['screens']
    with urlopen(ORIGINS[0]+'/screens',timeout=4) as r:
        rows = json.load(r)
    expected = {(device,x['key'],x['title']) for x in rows for device in ('phone','pad')
                if x['only'] in (None,device)}
    actual = {(d,k,x['title']) for k,x in items.items() for d in x['routes']}
    if actual != expected:
        raise SystemExit(f'一覧の定義と一致しません。{actual ^ expected}')
    ROOT.mkdir(parents=True,exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=ROOT,mode='w',delete=False) as f:
        f.write(str(path))
    os.replace(f.name,HOST_FILE)
    ensure_server()
    print(f'{len(expected)} routes, {ORIGINS[0]}/')


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        m = re.fullmatch('/render/'+SCENE, self.path)
        if not (self.headers.get('Host')==HOST and self.headers.get('Origin') in ORIGINS
                and self.headers.get('Content-Type')=='application/x-www-form-urlencoded'
                and self.headers.get('Content-Length')=='15' and m):
            return self.send_error(403)
        if self.rfile.read(15) != b'swiftui=refresh':
            return self.send_error(400)
        device,key=m.groups()
        if device+'/'+key not in registered():
            return self.send_error(404)
        if not RENDER_LOCK.acquire(blocking=False):
            code=409
        else:
            try:
                draw(device,key,'base')
                code=204
            except (Exception,SystemExit) as e:
                (ROOT/'last-error.txt').write_text(f'{device}/{key}\n{e}')
                code=503
            finally:
                RENDER_LOCK.release()
        self.send_response(code)
        self.send_header('Access-Control-Allow-Origin',self.headers['Origin'])
        self.send_header('Content-Length','0')
        self.end_headers()

    def do_GET(self):
        if self.headers.get('Host') != HOST:
            return self.send_error(403)
        origin = self.headers.get('Origin')
        if self.path == '/ready':
            content, mime = SIGNATURE, 'text/plain'
        elif origin not in ORIGINS:
            return self.send_error(403)
        elif self.path == '/available':
            scenes = registered()
            content, mime = json.dumps(scenes).encode(), 'application/json'
        elif m := re.fullmatch('/state/' + SCENE, self.path):
            folder = ROOT.joinpath(*m.groups())
            content = json.dumps(dict(versions=display_versions(folder),
                                      native=(folder/'base.png').is_file())).encode()
            mime = 'application/json'
        elif m := re.fullmatch('/' + SCENE, self.path):
            content = json.dumps(display_versions(ROOT.joinpath(*m.groups()))).encode()
            mime = 'application/json'
        elif m := re.fullmatch('/' + SCENE + r'/(base|A|B)\?v=(\d+)', self.path):
            device, key, slot, version = m.groups()
            folder = ROOT / device / key
            if display_versions(folder).get(slot) != version:
                return self.send_error(404)
            path = image_path(folder,slot)
            content = path.read_bytes()
            mime = 'image/png' if path.suffix == '.png' else 'image/jpeg'
        else:
            return self.send_error(404)
        self.server.last_seen = time.monotonic()
        self.send_response(200)
        if origin in ORIGINS:
            self.send_header('Access-Control-Allow-Origin', origin)
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(content)))
        self.end_headers()
        self.wfile.write(content)


def serve():
    with ThreadingHTTPServer(('127.0.0.1', PORT), Handler) as server:
        server.last_seen = time.monotonic()
        server.timeout = 30
        while time.monotonic() - server.last_seen < 4 * 3600:
            server.handle_request()


def ready():
    try:
        with urlopen('http://' + HOST + '/ready', timeout=1) as response:
            if response.read(64) != SIGNATURE:
                raise SystemExit('3327 は他のサービスが使用しています。')
            return True
    except URLError:
        return False


def ensure_server():
    if ready():
        return
    worker = subprocess.Popen([sys.executable, '-B', str(Path(__file__).resolve()), 'serve'],
                              start_new_session=True, stdin=subprocess.DEVNULL,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(50):
        time.sleep(.05)
        if ready():
            return
        if worker.poll() is not None:
            break
    raise SystemExit('SwiftUI の配信を開始できませんでした。3327 の使用状況を確認してください。')


def publish(args, folder):
    data = args.image.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n' or data[12:16] != b'IHDR' or data[-8:-4] != b'IEND':
        raise SystemExit('Xcode の PNG スナップショットを指定してください。')
    width, height = struct.unpack('>II', data[16:24])
    if width < 320 or not (.4 < width / max(height, 1) < .56 if args.device == 'phone'
                           else .62 < width / max(height, 1) < .82):
        raise SystemExit(f'端末の縦画面と異なるサイズです ({width} × {height})。')
    for slot in versions(folder):
        if slot != args.slot:
            with (folder / (slot + '.png')).open('rb') as f:
                if f.read(24)[16:24] != data[16:24]:
                    raise SystemExit('他の案と端末のサイズが違います。')
    subprocess.run(['sips', '-g', 'format', str(args.image)], check=True, stdout=subprocess.DEVNULL)
    folder.mkdir(parents=True, exist_ok=True)
    out = folder / (args.slot + '.png')
    with tempfile.NamedTemporaryFile(dir=folder, delete=False) as f:
        f.write(data)
    if out.exists() and out.read_bytes() != data:
        history = folder / 'history'
        history.mkdir(exist_ok=True)
        os.link(out, history / f'{args.slot}-{out.stat().st_mtime_ns}.png')
    os.replace(f.name, out)
    print(args.slot, width, height, hashlib.sha256(data).hexdigest()[:12])


def main():
    if len(sys.argv)==3 and sys.argv[1]=='register':
        return register(Path(sys.argv[2]))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--render', action='store_true')
    parser.add_argument('device', choices=['phone', 'pad'])
    parser.add_argument('key')
    parser.add_argument('slot', choices=SLOTS, nargs='?')
    parser.add_argument('image', type=Path, nargs='?')
    args = parser.parse_args()
    scene = args.device + '/' + args.key
    if not re.fullmatch(SCENE, scene) or bool(args.slot) != bool(args.image or args.render) or (args.image and args.render):
        parser.error('device key [base|A|B snapshot.png]')
    with urlopen(ORIGINS[0] + '/screens', timeout=3) as response:
        screens = json.load(response)
    if not any(x['key'] == args.key and x['only'] in (None, args.device) for x in screens):
        parser.error('一覧にない画面です。')
    with urlopen(ORIGINS[0] + '/app.js', timeout=3) as response:
        if b'#swiftui' not in response.read():
            raise SystemExit('この一覧はSwiftUI表示の追加が必要です。')
    folder = ROOT / scene
    ensure_server()
    if args.render:
        draw(args.device,args.key,args.slot)
    elif args.image:
        publish(args, folder)
    print(ORIGINS[0] + '/#swiftui/' + scene)


if __name__ == '__main__':
    serve() if sys.argv[1:] == ['serve'] else main()
