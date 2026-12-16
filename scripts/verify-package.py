"""Inspect extracted release files. Never print detected values."""
from pathlib import Path
import re
import subprocess
import sys
import zipfile


def require(test, message):
    if not test:
        raise SystemExit(message)


def inspect(data):
    for entry in (b'/Users' + b'/', b'/var/folders' + b'/', b'-----BEGIN ' + b'PRIVATE KEY',
                  b'-----BEGIN EC ' + b'PRIVATE KEY', b'private-' + b'vault',
                  b'local.scrcpy.' + b'confirm', b'MacIdentity;', b'MacPin;'):
        require(entry not in data and entry.decode().encode('utf-16le') not in data,
                'Unexpected local path, private component or key marker')


def main():
    mount, aapt, tunnel, notices = sys.argv[1:]
    volume = Path(mount)
    allowed = {'Applications', '日曜.app', 'LICENSE.txt', '安装说明.txt', '.fseventsd', '.Trashes',
               '.HFS+ Private Directory Data\r', '.DS_Store', '.TemporaryItems'}
    require({p.name for p in volume.iterdir()} <= allowed, 'Unexpected volume entry')
    app = volume / '日曜.app'
    expected = {'Contents/Info.plist', 'Contents/MacOS/Mirror', 'Contents/_CodeSignature/CodeResources'}
    expected.update('Contents/Resources/' + name for name in
                    ('Sun.icns', 'scrcpy.png', 'LICENSE', 'Yuehan.apk', 'Yuehan-Notifications.apk'))
    files = set()
    for path in app.rglob('*'):
        require(not path.is_symlink(), 'Unexpected link')
        if path.is_file():
            files.add(str(path.relative_to(app)))
            inspect(path.read_bytes())
    require(files == expected, 'Unexpected app inventory')
    for name in ('安装说明.txt', 'LICENSE.txt'):
        inspect((volume / name).read_bytes())
    for apk in (tunnel, notices):
        def dump(*args):
            return subprocess.check_output([aapt, 'dump', *args], text=True)
        xml = dump('xmltree', apk, 'AndroidManifest.xml')
        receiver = xml.split('E: receiver ', 1)
        require(len(receiver) == 2, 'Missing binding receiver')
        receiver = receiver[1].split('E: ', 1)[0]
        require('.PairReceiver' in receiver and 'android.permission.DUMP' in receiver,
                'Invalid receiver protection')
        info = dump('badging', apk)
        require(info.count('launchable-activity:') == int(apk == tunnel), 'Unexpected launcher')
        if apk == notices:
            require('android.permission.INTERNET' not in info, 'Unexpected notification permission')
        with zipfile.ZipFile(apk) as z:
            require(len(set(z.namelist())) == len(z.namelist()), 'Duplicate APK member')
            for member in z.namelist():
                require(re.fullmatch(r'AndroidManifest.xml|resources.arsc|classes.dex|'
                                     r'META-INF/(MANIFEST.MF|RELEASE.(RSA|SF))|'
                                     r'res/(drawable|mipmap)[\w-]*/(moon_\w+|ic_launcher)\.(xml|png)', member),
                        'Unexpected APK member')
                data = z.read(member)
                inspect(data)
                if member == 'classes.dex':
                    require(not re.search(rb'[a-fA-F0-9]{64}|MFkwEwYHKoZIzj0C[A-Za-z0-9+/]{80}', data),
                            'Possible embedded device identity')


if __name__ == '__main__':
    main()
