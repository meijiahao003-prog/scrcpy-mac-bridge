"""Run with /usr/bin/python3 tests/public/test_check.py."""
import binascii
import os
from pathlib import Path
import runpy
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

SCRIPT = Path(__file__).resolve().parents[2] / 'scripts/check-public.py'
MODULE = runpy.run_path(str(SCRIPT))
inspect = MODULE['inspect']


def chunk(tag, payload=b''):
    return (struct.pack('>I', len(payload)) + tag + payload
            + struct.pack('>I', binascii.crc32(tag + payload)))


class PublicTests(unittest.TestCase):
    def test_source(self):
        for payload in [
            'let ' + 'pin = "' + '7' * 6 + '"',
            '手机密码' + '为' + '6' * 6,
            'let ' + 'password = "' + 'fake' + '"',
            'ACCESS_TOKEN' + '=' + 'test-only',
            '-----BEGIN ' + 'PRIVATE KEY-----',
            'github_' + 'pat_' + 'f' * 32,
            'a9' * 32,
            '10.' + '0.1.7',
            'aa:' * 5 + 'bb',
            '/Users' + '/placeholder/work',
            'local.scrcpy.' + 'confirm',
            'a' + '@' + 'example.invalid',
        ]:
            self.assertIsNotNone(inspect('README.md', payload.encode()))
        for path in ['release.apk', 'private/Profile.swift', 'android/tunnel/MacPin.java',
                     'app.log', 'macos/Vault.swift', 'macos/Owner' + 'Bridge.swift', 'assets/key.pem']:
            self.assertIsNotNone(inspect(path, b''))
        self.assertIsNotNone(inspect('README.md', b'\x00\xff'))

    def test_scoped_exceptions(self):
        digest = MODULE['SCRCPY'].encode()
        self.assertIsNone(inspect('macos/Runtime.swift', digest))
        self.assertIsNotNone(inspect('README.md', digest))
        self.assertIsNotNone(inspect('macos/Runtime.swift', digest + b'0'))
        self.assertIsNone(inspect('scripts/build-secure.zsh', b'pin=$(generate)'))
        self.assertIsNone(inspect('macos/Trust.swift', b'let pin = text.trimmingCharacters()'))

    def test_png(self):
        path = 'macos/assets/Sun.png'
        image = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>2I5B', 1, 1, 8, 2, 0, 0, 0))
        image += chunk(b'IDAT', zlib.compress(bytes(4)))
        tail = chunk(b'IEND')
        self.assertIsNone(inspect(path, image + tail))
        for tag in [b'eXIf', b'tEXt', b'zTXt', b'iTXt']:
            self.assertIsNotNone(inspect(path, image + chunk(tag, b'private') + tail))
        self.assertIsNotNone(inspect(path, image + tail + b'junk'))
        self.assertIsNotNone(inspect(path, image[:-1] + tail))

    def test_index_is_not_worktree(self):
        # Isolate the disposable fixture from the real checkout, hooks and index.
        with tempfile.TemporaryDirectory() as scratch:
            repo = Path(scratch)
            env = {'PATH': os.environ['PATH'], 'HOME': scratch, 'GIT_CONFIG_NOSYSTEM': '1'}
            script = repo / 'scripts/check-public.py'
            script.parent.mkdir()
            script.write_bytes(SCRIPT.read_bytes())

            def run(*args):
                return subprocess.run(args, cwd=repo, env=env, stdout=subprocess.PIPE,
                                      stderr=subprocess.STDOUT)

            run('git', 'init', '-q').check_returncode()
            readme = repo / 'README.md'
            readme.write_text('safe')
            run('git', 'add', 'README.md').check_returncode()
            readme.write_text('pin' + '=' + '8' * 7)
            run(sys.executable, script).check_returncode()
            run('git', 'add', 'README.md').check_returncode()
            readme.write_text('safe')
            index = repo / '.git/index'
            original = index.read_bytes()
            result = run(sys.executable, script)
            self.assertEqual(result.returncode, 1)
            self.assertNotIn(b'8' * 7, result.stdout)
            self.assertEqual(original, index.read_bytes())


if __name__ == '__main__':
    unittest.main()
