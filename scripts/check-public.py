#!/usr/bin/env python3
"""Check the full index (or one committed tree) without inspecting local files.

This project-specific check cannot detect all sensitive information. Also review
the staged diff and icons before publishing. It never prints matching data.
"""
import argparse
import binascii
from pathlib import Path
import re
import struct
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCE = re.compile(
    r'(?:LICENSE|README\.md|SECURITY\.md|TOOLCHAIN\.txt|\.git(?:ignore|attributes)'
    r'|docs/[A-Za-z0-9_-]+\.md|macos/(?:Info\.plist|\w+\.swift)'
    r'|scripts/[\w-]+\.(?:zsh|swift|py)|tests/(?:[\w-]+/)*[\w-]+\.(?:py|swift|zsh)'
    r'|android/common/PairStore\.java|tests/android/PairStoreTest\.java'
    r'|android/(?:notifications|tunnel)/(?:AndroidManifest\.xml|\w+\.java'
    r'|res/(?:drawable|mipmap-anydpi-v\d+)/\w+\.xml))', re.ASCII)
ICON = re.compile(
    r'(?:macos/assets/Sun|android/(?:tunnel|notifications)/res/'
    r'(?:mipmap-(?:m|x{0,3}h)dpi/ic_launcher|drawable-xxxhdpi/moon_(?:foreground|background)))\.png')
PRIVATE = re.compile(
    r'(?i)(?:MacIdentity|MacPin|Owner[B]ridge|Launch[A]uthorization|Vault(?:[S]ettings)?|Confirm)\.'
    r'|(?:^|/)(?:private|secret|logs?|local|backup)[./_-]')

# These downloads are verified by the public build instructions. Restrict each
# exception to the exact line AND file to avoid exempting any user fingerprint.
SCRCPY = '    private static let archiveSHA = "' + (
    '7b7a3323ab4936bc' 'fee60b4312c58406' 'a8367339f528f5d3' 'a0b871798a8eaa26"')
CONTENTS = '    private static let contentsSHA = "' + (
    '2d423999bd1607f4' 'f2179b517e555799' '74645fbbcd1be1e1' 'fc36b982340f37c8"')
EXCEPTIONS = {
    'macos/Runtime.swift': {SCRCPY, CONTENTS},
    'TOOLCHAIN.txt': {
        '2a88ccb044a8fb00' '957be93245da6357' 'c11b55717511509d' '147cbcc5d93b2109  jdk.tgz',
        '0988cacad01b38a1' '8a47bac14a0695f2' '46bc76c1b06c0eeb' '8eb0dc825ab0c8e0  platform.zip',
        '530cdbd1ec315e14' '77624d7ed2f0f296' '2108d69f36eddba5' '894cef9ea2cedb48  build-tools.zip',
    },
    'tests/main.swift': {
        'let net = "192.168.' '0.2:5555 device model:phone transport_id:2"',
        'let net = "192.0.' '2.1:5555 device model:phone transport_id:2"',
        'let phone' 'Hash = "serial"',
    },
}

RULES = {
    'local path': r'(?<!\w)/(?:Users|home|private/var/folders|var/folders)/[^/\s]+|[A-Z]:\\Users\\',
    'private component': r'\blocal\.scrcpy\.confirm\b|private[-]vault|\b(?:Owner[B]ridge|Vault[S]ettings|Launch[A]uthorization)\b',
    'key material': r'-----BEGIN [A-Z0-9 ]+-----|\bssh-(?:rsa|ed25519)\s+|\b(?:[a-f0-9]{32,}|[a-z0-9+/]{60,}={0,2})\b',
    'access token': r'\b(?:gh[pousr]_|github_pat_|sk-|AKIA|ASIA|xox[baprs]-|Bearer\s+)[\w.-]{12,}|://[^\s/]+@',
    'credential literal': (
        r"""(?:\b\w*(?:password|passwd|pwd|passphrase|apikey|api_key|secret|token|pin|serial(?:no)?|ssid|android_id|phonehash|networkhash)|密码|口令|序列号|配对码)"""
        r"""["']?\s*(?:[:：]|=(?!=)|为|是)\s*(?:["'](?![\$%\\])[^"']+["']|\d{4,})"""),
    'plain credential': r'^\s*(?:export\s+)?(?:\w*_)?(?:password|passwd|pwd|api_key|secret|token|pin|serialno|android_id|ssid)\s*=\s*[\w+./-]+\s*$',
    'numeric passcode': r'(?:密码|口令|配对码|\bpin\b)\D{0,10}\d{4,}|^\s*\d{4,12}\s*$',
    'device address': r'(?<![\w.])(?<!jdk-)(?<!hotspot_)(?!(?:127\.0\.0\.1|0\.0\.0\.0)\b)(?:\d{1,3}\.){3}\d{1,3}(?![\w.])|\b(?:[a-f0-9]{2}[:-]){5}[a-f0-9]{2}\b',
    'personal metadata': r'\b(?!icon_\d+x\d+@2x\.png)[\w.+-]+@[\w.-]+\.[a-z]{2,}\b|\b[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}\b',
}
PATTERNS = [(name, re.compile(pattern, re.I)) for name, pattern in RULES.items()]


def clean_png(data):
    """Only the icon generator's image chunks are allowed, no metadata or tail."""
    if not data.startswith(b'\x89PNG\r\n\x1a\n'):
        return False
    pos = 8
    pixels = False
    while pos + 12 <= len(data):
        size, tag = struct.unpack_from('>I4s', data, pos)
        end = pos + size + 12
        if end > len(data) or binascii.crc32(data[pos + 4:end - 4]) != int.from_bytes(data[end - 4:end], 'big'):
            return False
        if pos == 8:
            if tag != b'IHDR' or size != 13:
                return False
        elif tag == b'IDAT':
            pixels |= size > 0
        elif tag == b'IEND':
            return pixels and not size and end == len(data)
        elif tag != b'sRGB' or size != 1:
            return False
        pos = end
    return False


def inspect(path, data):
    if PRIVATE.search(path):
        return 'private file'
    if ICON.fullmatch(path):
        return None if clean_png(data) else 'unrecognized image or metadata'
    if not SOURCE.fullmatch(path):
        return 'unexpected file'
    try:
        text = data.decode('utf-8')
    except UnicodeError:
        return 'binary data'
    if '\0' in text:
        return 'binary data'
    allowed = EXCEPTIONS.get(path, ())
    for n, line in enumerate(text.splitlines(), 1):
        if line in allowed:
            continue
        for label, pattern in PATTERNS:
            if pattern.search(line):
                return f'{label} (line {n})'
    return None


def git(*args):
    return subprocess.check_output(['git', '--no-replace-objects', *args], cwd=ROOT,
                                   stderr=subprocess.DEVNULL)


def snapshot(revision):
    if revision is None:
        records = git('ls-files', '--stage', '-z')
    else:
        tree = git('rev-parse', '--verify', '--end-of-options', revision + '^{tree}')
        records = git('ls-tree', '-rz', tree.strip().decode('ascii'))
    if not records:
        raise ValueError()
    for row in records.rstrip(b'\0').split(b'\0'):
        meta, raw_name = row.split(b'\t', 1)
        mode, second, third = meta.split()
        kind, oid = (third, second) if revision is None else (second, third)
        if mode not in (b'100644', b'100755') or kind not in (b'0', b'blob'):
            yield 'link, submodule or merge conflict'
        elif int(git('cat-file', '-s', oid)) > 2 * 1024 * 1024:
            yield 'oversized file'
        else:
            yield inspect(raw_name.decode('utf-8'), git('cat-file', 'blob', oid))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--revision', metavar='REF', help='check this tree instead of the Git index')
    args = parser.parse_args()
    try:
        results = list(snapshot(args.revision))
    except (OSError, ValueError, subprocess.CalledProcessError):
        print('Cannot verify Git snapshot.', file=sys.stderr)
        return 2
    for number, issue in enumerate(results, 1):
        if issue:
            print(f'Blocked file #{number}: {issue}', file=sys.stderr)
    if any(results):
        return 1
    print(f'Public snapshot checks passed ({len(results)} files).')
    return 0


if __name__ == '__main__':
    sys.exit(main())
