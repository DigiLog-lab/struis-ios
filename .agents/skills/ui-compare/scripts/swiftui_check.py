"""Check the running gallery against the generated previews without launching a simulator."""
from collections import Counter
import json
from pathlib import Path
from urllib.request import Request, urlopen

import swiftui
from swiftui_all import catalog


def get(path, *, gallery=False):
    origin = swiftui.ORIGINS[0]
    base = origin if gallery else 'http://' + swiftui.HOST
    with urlopen(Request(base + path, headers={'Origin': origin}), timeout=10) as response:
        return response.read()


def check():
    root = swiftui.host()
    manifest = json.loads((root / 'gallery.json').read_text())
    screens = manifest['screens']
    expected = catalog(Path(manifest['checkout']))
    rows = json.loads(get('/screens', gallery=True))
    routes = {device + '/' + row['key']: row['title'] for row in rows
              for device in ('phone', 'pad') if row['only'] in (None, device)}
    available = json.loads(get('/available'))
    generated = {d + '/' + k: item['title'] for k, item in expected.items() for d in item['routes']}
    if (generated != routes or sorted(available) != sorted(routes)
            or set(expected) != set(screens)):
        raise ValueError('一覧と SwiftUI の画面定義が一致しません。')

    files = set()
    devices, sources = Counter(), Counter()
    for scene, title in routes.items():
        device, key = scene.split('/')
        item = screens[key]
        path = root / item['tabletPath' if device == 'pad' else 'path'].removeprefix('strius/')
        source = path.read_text()
        if (path in files or source.count('#Preview(') != 1 or item['index'] != 0
                or item['title'] != title or item['routes'] != expected[key]['routes']
                or f'GalleryScene("{key}"' not in source or ('tablet: true' in source) != (device == 'pad')):
            raise ValueError(f'{scene} のプレビュー定義を確認してください。')
        files.add(path)
        state = json.loads(get('/state/' + scene))
        if 'base' not in state['versions']:
            raise ValueError(f'{scene} の現行画像がありません。')
        for slot, version in state['versions'].items():
            image = get(f'/{scene}/{slot}?v={version}')
            if slot == 'base' and not state['native']:
                if not image.startswith(b'\xff\xd8') or image != get('/' + scene, gallery=True):
                    raise ValueError(f'{scene} の撮影画像が一致しません。')
            elif not image.startswith(b'\x89PNG\r\n\x1a\n'):
                raise ValueError(f'{scene}/{slot} の PNG を確認してください。')
        devices[device] += 1
        sources['Xcode' if state['native'] else 'Simulator'] += 1
    print(f'{len(files)} previews', dict(devices), dict(sources))


if __name__ == '__main__':
    check()
