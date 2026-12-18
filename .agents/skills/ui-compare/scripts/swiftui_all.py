#!/usr/bin/env python3
"""Generate an isolated simulator-only SwiftUI preview project from the gallery's launch recipes."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import tempfile
from unittest.mock import patch

BUNDLE = 'local.struis.gallery'
DEVICES = ('phone', 'pad')


def catalog(checkout):
    path = checkout / 'scripts/dev/preview/screens.py'
    spec = importlib.util.spec_from_file_location('gallery_screens', path)
    screens = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(screens)
    result = {}
    for key, scene in screens.SCENES.items():
        if not re.fullmatch('[A-Za-z0-9_-]+', key):
            raise ValueError(key)
        routes = {}
        for device in DEVICES:
            if scene['only'] not in (None, device):
                continue
            # Same transformation as simctl, without booting or launching anything.
            with patch.object(screens, 'sim') as sim, patch.dict(os.environ, {}, clear=True):
                screens.launch(device, 'preview', key)
            args, kwargs = sim.call_args
            assert args[:4] == ('launch', '--terminate-running-process', 'preview', screens.BUNDLE)
            env = {k.removeprefix('SIMCTL_CHILD_'): v for k, v in kwargs['env'].items()}
            assert env['STRUIS_PREVIEW_SCREEN'] == key and env['STRUIS_LEDGER'] == 'memory'
            assert env['STRUIS_DEVICE_TURNS'] == 'mock' and env['STRUIS_DEVICE_RUNTIME'] == '0'
            assert env['STRUIS_ICLOUD_SYNC'] == 'off' and env['STRUIS_IOS_USE_FIXTURES'] == '1'
            routes[device] = dict(env=env, flags=list(args[4:]))
        result[key] = dict(title=scene['title'], group=scene['group'], routes=routes)
    return result


def unique(text, old, new):
    if text.count(old) != 1:
        raise ValueError('Unexpected source structure: ' + old)
    return text.replace(old, new)


def project(text, files):
    # Keep the real app's Swift sources, library dependencies, fonts and math resources.
    # No embedded runtime, Python packaging or runtime extension for in-memory turns.
    for name in ['Embed Native Frameworks','Embed Runtime Extension','Package Python','PythonModules in Resources']:
        text, count = re.subn(r'(?m)^\s*[0-9A-F]{24} /\* '+name+r' \*/,\n','',text)
        if count != 1:
            raise ValueError(name)
    target = text.index('/* Build configuration list for PBXNativeTarget "strius" */;')
    end = text.index('name = strius;', target)
    body = text[target:end]
    body = re.sub(r'dependencies = \([^)]*\);', 'dependencies = ();', body)
    text = text[:target]+body+text[end:]
    for name in files:
        for comment, isa in [('striusApp.swift','PBXFileReference'), ('striusApp.swift in Sources','PBXBuildFile')]:
            line = next(x for x in text.splitlines() if '/* '+comment+' */ = {isa = '+isa in x)
            old = line.strip().split()[0]
            new = hashlib.sha256((name+isa).encode()).hexdigest()[:24].upper()
            if isa == 'PBXFileReference':
                ref = old, new
            extra = line.replace(old, new).replace('striusApp.swift',name).replace(*ref)
            text = unique(text, line, line+'\n'+extra)
            entry = old+' /* '+comment+' */,'
            text = unique(text, entry, entry+'\n\t\t\t\t'+entry.replace(old,new).replace('striusApp.swift',name))
    text = text.replace('PRODUCT_BUNDLE_IDENTIFIER = "$(STRUIS_BUNDLE_ID_BASE)";',
                        'PRODUCT_BUNDLE_IDENTIFIER = '+BUNDLE+';')
    text = text.replace('CODE_SIGN_ENTITLEMENTS = NativeRuntime/Runtime.entitlements;', '')
    text = text.replace('SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";','SUPPORTED_PLATFORMS = iphonesimulator;')
    return text


def generate(root, items):
    sources = {}
    for file in (root/'strius').rglob('*.swift'):
        data = file.read_text().replace('ProcessInfo.processInfo.environment', 'GalleryLaunch.environment')
        data = data.replace('ProcessInfo.processInfo.arguments', 'GalleryLaunch.arguments').replace('CommandLine.arguments','GalleryLaunch.arguments')
        if file.name == 'TimelineParts.swift':
            data = unique(data,'UIDevice.current.userInterfaceIdiom == .pad',
                          '(GalleryLaunch.environment["STRUIS_GALLERY_PAD"] == "1" || UIDevice.current.userInterfaceIdiom == .pad)')
        if file.name == 'striusApp.swift':
            data = unique(data, '@main\nstruct striusApp: App {', 'struct GalleryRoot: View {')
            data = unique(data, 'var body: some Scene {\n        WindowGroup {', 'var body: some View {\n        Group {')
        sources[str(file.relative_to(root))] = data
    routes = {d+'/'+key:value for key,item in items.items() for d,value in item['routes'].items()}
    swift = (Path(__file__).parent/'GalleryLaunch.swift').read_text()
    sources['strius/GalleryLaunch.swift'] = unique(swift, '__ROUTES__', json.dumps(routes,ensure_ascii=False,separators=(',',':')))
    files = ['GalleryLaunch.swift']
    # Keep exactly one macro per file. Xcode can reorder multiple macros after a source change.
    for i,(key,item) in enumerate(items.items(), 1):
        name = 'Gallery%02d.swift' % i
        files.append(name)
        title = json.dumps(item['title'], ensure_ascii=False)
        sources['strius/'+name] = f'import SwiftUI\n\n#Preview({title}) {{ GalleryScene("{key}") }}\n'
        item.update(path='strius/strius/'+name, index=0)
        if 'pad' in item['routes']:
            tablet = 'Tablet%02d.swift' % i
            files.append(tablet)
            item['tabletPath'] = 'strius/strius/'+tablet
            sources['strius/'+tablet] = (f'import SwiftUI\n\n#Preview({title}, traits: .fixedLayout(width: 820, height: 1180)) {{\n'
                                         f'    GalleryScene("{key}", tablet: true)\n'
                                         '        .frame(width: 820, height: 1180)\n'
                                         '        .environment(\\.horizontalSizeClass, .regular)\n'
                                         '        .environment(\\.verticalSizeClass, .regular)\n'
                                         '}\n')
    pbx = 'strius.xcodeproj/project.pbxproj'
    sources[pbx] = project((root/pbx).read_text(), files)
    # Validate the same inputs on initial generation and on sync, including binary assets.
    contents = {name: text.encode() for name, text in sources.items()}
    contents['Info.plist'] = (root/'Info.plist').read_bytes()
    for folder in ('strius', 'NativeRuntime/Resources', 'NativeRuntime/Licenses'):
        for file in (root/folder).rglob('*'):
            if file.is_file() and file.name != '.DS_Store' and file.suffix != '.swift':
                contents[str(file.relative_to(root))] = file.read_bytes()
    return contents


def prepare(args):
    root = args.checkout.resolve()
    host = args.sync.resolve() if args.sync else Path(tempfile.mkdtemp(prefix='StruisGallery-')).resolve()
    items = catalog(root)
    sources = generate(root,items)
    hashes = {path: hashlib.sha256(data).hexdigest() for path, data in sources.items()}
    meta = host/'gallery.json'
    if args.sync:
        old = json.loads(meta.read_text())
        if old['checkout'] != str(root) or set(old['hashes']) != set(sources):
            raise SystemExit('プロジェクト構成が変わりました。新規生成してください。')
        for file in sources:
            dest = host/file
            if not dest.is_file() or hashlib.sha256(dest.read_bytes()).hexdigest() not in (old['hashes'][file],hashes[file]):
                raise SystemExit('未反映の案を保護するため同期を中止しました。'+file)
    else:
        for folder in ['strius','strius.xcodeproj','Config','NativeRuntime/Resources','NativeRuntime/Licenses','NativeRuntime/Shared','NativeRuntime/Worker','NativeRuntime/NativeLibrary/include-operations']:
            shutil.copytree(root/folder,host/folder,ignore=shutil.ignore_patterns('xcuserdata','.build'))
        vendor = (args.vendor or root/'NativeRuntime/Vendor').resolve()/'NativeOperations.xcframework'
        if not vendor.is_dir():
            raise SystemExit('NativeOperations.xcframework がある --vendor を指定してください。')
        shutil.copytree(vendor,host/'NativeRuntime/Vendor/NativeOperations.xcframework')
    for file,data in sources.items():
        dest = host/file
        if not dest.exists() or dest.read_bytes() != data:
            dest.write_bytes(data)
    meta.write_text(json.dumps(dict(checkout=str(root),screens=items,hashes=hashes),ensure_ascii=False,indent=2))
    print({d: sum(d in s['routes'] for s in items.values()) for d in DEVICES})
    if getattr(args,'register',False):
        from swiftui import register
        register(host)
    print(host/'strius.xcodeproj')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('checkout', type=Path)
    parser.add_argument('--vendor', type=Path)
    parser.add_argument('--sync', type=Path)
    parser.add_argument('--register', action='store_true', help='生成後にローカルの画面一覧へ登録する')
    prepare(parser.parse_args())


if __name__ == '__main__':
    main()
