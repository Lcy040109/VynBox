# Offline staging from verified upstream archives. Run after building libmeta.so.
from pathlib import Path
from hashlib import sha256
import gzip
import os
import shutil
import struct
import sys
import tarfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path(os.environ.get('VYNBOX_CACHE', r'D:\tmp\islet-build-1218')) / 'android-phase4'
DEST = ROOT / 'libclash/android/arm64-v8a'
ARTIFACTS = {
    'libsmart.so': ('mihomo-android-arm64-v8-alpha-smart-1348c4d.gz',
                    'c9ca54f099e2d08fbd0147404dae5a4a4643a49efc810183d59f37eb92091046'),
    'libsingbox.so': ('sing-box-1.14.9-android-arm64.tar.gz',
                      'b938e6e136bcf461d0c805a7f97499ee2cb19182df27d8f3af678a4601709b00'),
    'libxray.so': ('Xray-android-arm64-v8a.zip',
                   'edcefc25b9b3195b11e18624c8269a969d6aabc39c6298a9a5ab29de15d46f3b'),
}

def extract(archive):
    if archive.suffix == '.zip':
        with zipfile.ZipFile(archive) as z:
            return z.read('xray')
    if archive.name.endswith('.tar.gz'):
        with tarfile.open(archive) as t:
            member, = [m for m in t if m.isfile() and m.name.endswith('/sing-box')]
            return t.extractfile(member).read()
    return gzip.decompress(archive.read_bytes())

def binaries():
    source = (ROOT/'android/app/src/main/kotlin/com/appshub/bettbox/plugins/PackagedBackend.kt').read_text(encoding='utf8')
    for lib,(archive,digest) in ARTIFACTS.items():
        path = CACHE/archive
        assert sha256(path.read_bytes()).hexdigest() == digest, archive
        data = extract(path)
        assert sha256(data).hexdigest() in source, lib
        yield lib,data

def verify(apk):
    with zipfile.ZipFile(apk) as z:
        assert z.testzip() is None
        names = [p for p in z.namelist() if p.endswith('.so')]
        for path in names:
            assert path.startswith('lib/arm64-v8a/'),path
            header = z.read(path)[:20]
            assert header[:6] == b'\x7fELF\x02\x01' and struct.unpack_from('<H',header,18)[0] == 183,path
        for lib,data in binaries():
            assert z.read('lib/arm64-v8a/'+lib) == data, lib
            print(lib,sha256(data).hexdigest())
        meta=z.read('lib/arm64-v8a/libmeta.so')
        jni=z.read('lib/arm64-v8a/libcore.so')
        assert b'setAppBackend' in meta and b'startTUN' in meta
        assert b'Java_com_appshub_bettbox_core_Core_setBackend' in jni
        print('libmeta.so',sha256(meta).hexdigest())
        print('ARM64 libraries:',len(names),'APK',sha256(apk.read_bytes()).hexdigest())

if __name__ == '__main__':
    if not __debug__:
        raise RuntimeError('Use Python without -O')
    if sys.argv[1:] == ['stage']:
        DEST.mkdir(parents=True,exist_ok=True)
        for lib,data in binaries():
            (DEST/lib).write_bytes(data)
        for name in ('libmeta.h','libmeta.so'):
            shutil.copyfile(CACHE/name, DEST/name)
    elif len(sys.argv)==3 and sys.argv[1]=='verify':
        verify(Path(sys.argv[2]))
    else:
        raise SystemExit('Use stage or verify <apk>')
