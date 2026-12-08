"""Tests for Ad Hoc prototype self-UI-test preset and mock-grading Info.plist patching."""
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import prototype  # noqa: E402


class PrototypePresetPatchTests(unittest.TestCase):
    def make_workspace(self) -> Path:
        root = Path(tempfile.mkdtemp())
        worker = root / prototype.WORKER_SOURCE
        worker.parent.mkdir(parents=True, exist_ok=True)
        worker.write_text(f'// worker\nlet point = {prototype.WORKER_LITERAL}\n')
        (root / 'Config').mkdir(parents=True, exist_ok=True)
        (root / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleDisplayName': 'Struis'}))
        return root

    def test_patch_workspace_writes_preset_and_mock_grading(self):
        root = self.make_workspace()
        meta = {'issue': 191, 'variant': 'a', 'bundleId': 'com.digiloglab.strius.preview.s01'}
        with mock.patch.object(prototype, 'run', return_value=b''):
            prototype.patch_workspace(meta, 1, root, preset='seeded', mock_grading='wrongRedPen')
        info = plistlib.loads((root / 'Info.plist').read_bytes())
        self.assertEqual(info['CFBundleDisplayName'], '191A Struis')
        self.assertEqual(info['StruisPrototypePreset'], 'seeded')
        self.assertEqual(info['StruisPrototypeMockGrading'], 'wrongRedPen')

    def test_patch_workspace_preserves_explicit_off_and_omits_empty(self):
        root = self.make_workspace()
        (root / 'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleDisplayName': 'Struis',
            'StruisPrototypePreset': 'onboarding',
            'StruisPrototypeMockGrading': 'correct',
        }))
        meta = {'issue': 191, 'variant': 'a', 'bundleId': 'com.digiloglab.strius.preview.s01'}
        with mock.patch.object(prototype, 'run', return_value=b''):
            prototype.patch_workspace(meta, 2, root, preset='none', mock_grading='off')
        info = plistlib.loads((root / 'Info.plist').read_bytes())
        self.assertNotIn('StruisPrototypePreset', info)
        self.assertEqual(info['StruisPrototypeMockGrading'], 'off')

        root2 = self.make_workspace()
        (root2 / 'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleDisplayName': 'Struis',
            'StruisPrototypePreset': 'onboarding',
            'StruisPrototypeMockGrading': 'correct',
        }))
        with mock.patch.object(prototype, 'run', return_value=b''):
            prototype.patch_workspace(meta, 3, root2, preset='', mock_grading='')
        info = plistlib.loads((root2 / 'Info.plist').read_bytes())
        self.assertNotIn('StruisPrototypePreset', info)
        self.assertNotIn('StruisPrototypeMockGrading', info)

    def test_normalize_rejects_unknown_values(self):
        with self.assertRaises(SystemExit):
            prototype.normalize_preset('invalid')
        with self.assertRaises(SystemExit):
            prototype.normalize_mock_grading('invalid')


if __name__ == '__main__':
    unittest.main()
