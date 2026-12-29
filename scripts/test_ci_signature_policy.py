import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest import mock

spec = importlib.util.spec_from_file_location('ci_signature_policy', Path(__file__).with_name('ci-signature-policy.py'))
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)


class Policy(unittest.TestCase):
    def test_real_runtime_bit_not_text_or_other_flags(self):
        self.assertEqual(policy.signature_flags("CodeDirectory v=20400 size=540 flags=0x0(none) hashes=3+0"), 0)
        self.assertTrue(policy.signature_flags("CodeDirectory v=20500 size=120 flags=0x10002(adhoc,runtime)") & policy.RUNTIME_BIT)
        with self.assertRaises(ValueError):
            policy.signature_flags("Identifier=example.runtime\n")

    def test_nested_executables_and_dylibs_are_not_hidden_by_file_names(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ('MacOS/Main', 'Frameworks/lib.dylib', 'Resources/nested', 'PlugIns/P.appex/Contents/MacOS/P', 'Library/HelperTools/H'):
                target = root / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(bytes.fromhex('cffaedfe') + b'synthetic')
            (root / 'Resources/picture').write_bytes(b'PNG')
            (root / 'Resources/link').symlink_to(root / 'MacOS/Main')
            self.assertEqual(len(list(policy.macho_files(root))), 5)

    def test_non_hardened_app_is_reported_and_debug_entitlements_are_always_refused(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory)
            main = app / 'Contents/MacOS/A'
            main.parent.mkdir(parents=True)
            main.write_bytes(bytes.fromhex('cffaedfe') + b'synthetic')
            (app / 'Contents/Info.plist').write_bytes(policy.plistlib.dumps({'CFBundleExecutable':'A'}))

            def display(command):
                return 'arm64 x86_64' if command[0].endswith('lipo') else 'CodeDirectory v=20500 flags=0x0(none)'
            with mock.patch.object(policy, 'text', display), mock.patch.object(policy.subprocess, 'run') as run:
                run.return_value.stdout = b''
                lines, failures = policy.audit(app, False)
                self.assertEqual(failures, 0)
                self.assertTrue(any('| x86_64 | off | none |' in row for row in lines))
                self.assertEqual(policy.audit(app, True)[1], 2)
                run.return_value.stdout = policy.plistlib.dumps({'com.apple.security.cs.disable-library-validation':True})
                self.assertEqual(policy.audit(app, False)[1], 2)


if __name__ == '__main__':
    unittest.main()
