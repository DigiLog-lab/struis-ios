"""Regression checks for preview updates. Run directly with python3 -B, without Xcode."""
from argparse import Namespace
from contextlib import redirect_stdout
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import swiftui_all
from swiftui_render import XcodeBridge


class PreviewUpdateTests(unittest.TestCase):
    def test_bridge_reads_notification_and_response_from_one_write(self):
        worker = r"""
import json, os, sys
for line in sys.stdin.buffer:
    call = json.loads(line)
    if 'id' in call:
        reply = json.dumps({'id':call['id'], 'result':call['method']}).encode()
        os.write(1, b'{"method":"progress"}\n' + reply + b'\n')
"""
        with subprocess.Popen([sys.executable, '-c', worker], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as process:
            with patch.object(subprocess, 'Popen', return_value=process):
                with XcodeBridge() as bridge:
                    self.assertEqual(bridge.call('render', {}, timeout=2), 'render')

    def test_sync_updates_resources_and_preserves_edits(self):
        with tempfile.TemporaryDirectory() as directory, redirect_stdout(io.StringIO()):
            root = Path(directory) / 'source'
            host = Path(directory) / 'preview'
            for folder in ('strius/Resources', 'strius.xcodeproj', 'Config', 'NativeRuntime/Resources',
                           'NativeRuntime/Licenses', 'NativeRuntime/Shared', 'NativeRuntime/Worker',
                           'NativeRuntime/NativeLibrary/include-operations', 'NativeRuntime/Vendor/NativeOperations.xcframework'):
                (root/folder).mkdir(parents=True)
            (root/'Info.plist').write_text('<plist/>')
            (root/'strius.xcodeproj/project.pbxproj').write_text('')
            css = Path('strius/Resources/struis-math.css')
            image = Path('strius/Resources/icon.png')
            (root/css).write_text('body{}')
            (root/image).write_bytes(b'\xff')
            args = Namespace(checkout=root, sync=None, vendor=None)
            with patch.object(swiftui_all, 'catalog', return_value={}), \
                    patch.object(swiftui_all, 'project', return_value=''), \
                    patch.object(tempfile, 'mkdtemp', return_value=str(host)):
                swiftui_all.prepare(args)
                args.sync = host
                (root/css).write_text('body{margin:0}')
                (root/image).write_bytes(b'\xfe')
                swiftui_all.prepare(args)
                self.assertEqual((host/css).read_bytes(), (root/css).read_bytes())
                self.assertEqual((host/image).read_bytes(), (root/image).read_bytes())
                (host/css).write_text('body{margin:1em}')
                (root/image).write_bytes(b'\xfd')
                with self.assertRaisesRegex(SystemExit, '未反映'):
                    swiftui_all.prepare(args)
                self.assertEqual((host/css).read_text(), 'body{margin:1em}')
                self.assertEqual((host/image).read_bytes(), b'\xfe')


if __name__ == '__main__':
    unittest.main()
