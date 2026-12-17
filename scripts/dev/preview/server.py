"""Struis の開発用画面一覧。専用端末と localhost 内だけで動作。"""
import mimetypes
import tempfile, time, threading, json, subprocess, os
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit
from screens import CACHE, ROOT, SCENES, devices, open_scene, capture

port = int(os.environ.get('STRUIS_PREVIEW_PORT', '3324'))
targets = devices()
locks = {key: threading.Lock() for key in targets}

def mirror(device):
    info = json.loads((Path(os.environ.get('TMPDIR',tempfile.gettempdir())) / 'serve-sim' / ('server-'+targets[device]+'.json')).read_text())
    if info['device'] != targets[device]: raise ValueError()
    return 'http://localhost:'+str(int(info['port']))+'/'

# 操作中の端末で撮影を中断し、一覧に戻ったときに再開する。
active = {d:threading.Event() for d in targets}

# チャットごとに開いた端末を管理する。別タブが一覧へ戻っても操作中の端末は維持する。
owners = {}
owner_lock = threading.Lock()

def select_tab(tab, device=None):
    request = (tab, object())
    with owner_lock:
        for name, event in active.items():
            if name == device:
                event.set()
                owners[name] = request
            elif name in owners and owners[name][0] == tab:
                del owners[name]
                event.clear()
    return request

def fill(device):
    refresh = os.getenv('STRUIS_PREVIEW_REFRESH', '').split()
    keys = dict.fromkeys([k for k in refresh if k in SCENES] + list(SCENES))
    for key in keys:
        item = SCENES[key]
        if item['only'] not in (None, device): continue
        path = CACHE/device/(key+'.jpg')
        if key not in refresh and 'all' not in refresh and path.is_file(): continue
        while True:
            while active[device].is_set(): time.sleep(.3)
            with locks[device]:
                if active[device].is_set(): continue
                try: capture(device,targets[device],key,interrupted=active[device].is_set)
                except InterruptedError: continue
                except Exception as err: print('FAIL',device,key,err,flush=True)
                break

class Handler(BaseHTTPRequestHandler):
    def log_request(self, code='-', size='-'):
        if self.command != 'GET' or code != 200: super().log_request(code,size)

    def send_data(self, body, kind='application/json'):
        self.send_response(200)
        self.send_header('Content-Type', kind)
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('X-Frame-Options','DENY')
        self.send_header('Cache-Control','no-cache')
        self.send_header('Content-Length',str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def local(self):
        return self.headers.get('Host') in (f'localhost:{port}',f'127.0.0.1:{port}')

    def do_GET(self):
        if not self.local(): return self.send_error(403)
        url = urlsplit(self.path).path
        if url=='/screens':
            rows = [dict(key=k,group=v['group'],title=v['title'],only=v['only'],
                         images={d:int((CACHE/d/(k+'.jpg')).stat().st_mtime) for d in targets if (CACHE/d/(k+'.jpg')).is_file()}) for k,v in SCENES.items()]
            return self.send_data(json.dumps(rows,ensure_ascii=False).encode())
        if url in ['/', '/index.html','/app.js','/style.css']:
            file = ROOT/(url[1:] or 'index.html')
        else:
            parts = url.strip('/').split('/')
            if len(parts)!=2 or parts[0] not in targets or parts[1] not in SCENES: return self.send_error(404)
            file = CACHE/parts[0]/(parts[1]+'.jpg')
        if not file.is_file(): return self.send_error(404)
        self.send_data(file.read_bytes(),mimetypes.guess_type(file.name)[0])

    def do_POST(self):
        if not self.local() or self.headers.get('Origin') != 'http://'+self.headers['Host'] or self.headers.get('X-Struis')!='preview':
            return self.send_error(403)
        tab = self.headers.get('X-Struis-Tab', 'legacy')
        if self.path=='/release':
            select_tab(tab)
            return self.send_data(b'{}')
        parts = self.path.split('/')
        if len(parts)!=4 or parts[1]!='open': return self.send_error(404)
        device,key=parts[2:]
        if device not in targets or key not in SCENES or SCENES[key]['only'] not in [None,device]: return self.send_error(404)
        request = select_tab(tab, device)
        def interrupted():
            with owner_lock:
                return owners.get(device) is not request
        try:
            with locks[device]:
                if interrupted(): raise InterruptedError()
                url=mirror(device)
                open_scene(device, targets[device], key, interrupted=interrupted)
                if interrupted(): raise InterruptedError()
            self.send_data(json.dumps({'url':url}).encode())
        except InterruptedError:
            # 「一覧へ」でユーザーが開く処理を中断した。別の起動要求を解除しない。
            self.send_response(204)
            self.end_headers()
        except (OSError, ValueError, subprocess.SubprocessError) as err:
            with owner_lock:
                if owners.get(device) is request:
                    del owners[device]
                    active[device].clear()
            print(err,flush=True)
            self.send_error(503)

if __name__=='__main__':
    server=ThreadingHTTPServer(('127.0.0.1',port),Handler)
    print(f'http://localhost:{port}/',flush=True)
    for d in targets: threading.Thread(target=fill,args=(d,),daemon=True).start()
    server.serve_forever()
