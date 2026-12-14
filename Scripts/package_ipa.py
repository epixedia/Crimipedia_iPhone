"""Package the iPhone app produced by xcodebuild archive for Sideloadly."""
from pathlib import Path
import argparse
import collections
import hashlib
import json
import os
import plistlib
import stat
import struct
import zipfile

ARM64 = 0x0100000C


def contains_arm64(header):
    if len(header) < 8:
        return False
    magic = header[:4]
    if magic in (bytes.fromhex('cffaedfe'), bytes.fromhex('feedfacf')):
        endian = '<' if magic == bytes.fromhex('cffaedfe') else '>'
        return struct.unpack_from(endian + 'I', header, 4)[0] == ARM64
    if magic in (bytes.fromhex('cafebabe'), bytes.fromhex('cafebabf')):
        count = struct.unpack_from('>I', header, 4)[0]
        width = 20 if magic == bytes.fromhex('cafebabe') else 32
        if not 0 < count <= 64 or len(header) < 8 + count * width:
            return False
        return any(struct.unpack_from('>I', header, 8 + i * width)[0] == ARM64 for i in range(count))
    return False


def package(archive, destination):
    app = archive / 'Products/Applications/Crimipedia.app'
    info_path = app / 'Info.plist'
    if not info_path.is_file():
        raise ValueError('Xcode no ha generado Crimipedia.app dentro del archivo.')
    info = plistlib.loads(info_path.read_bytes())
    binary = app / info['CFBundleExecutable']
    with binary.open('rb') as stream:
        header = stream.read(4096)
    if not contains_arm64(header):
        raise ValueError('El ejecutable archivado no contiene la arquitectura iPhone arm64.')
    platforms = {str(value).lower() for value in info.get('CFBundleSupportedPlatforms', [])}
    if 'iphoneos' not in platforms and info.get('DTPlatformName', '').lower() != 'iphoneos':
        raise ValueError('El archivo generado corresponde a otro destino, no a iPhone.')
    catalog_path = app / 'Archive/catalog.json'
    if not catalog_path.is_file():
        raise ValueError('Falta el catálogo integrado dentro de la aplicación.')
    catalog = json.loads(catalog_path.read_text(encoding='utf-8-sig'))
    records = catalog.get('records')
    if not isinstance(records, list) or not records:
        raise ValueError('El catálogo integrado está vacío o no es válido.')
    destination.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(destination, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as output:
        for path in sorted(app.rglob('*')):
            relative = 'Payload/Crimipedia.app/' + path.relative_to(app).as_posix()
            if path.is_symlink():
                target = os.readlink(path)
                if not path.resolve().is_relative_to(app.resolve()):
                    raise ValueError('El paquete contiene un enlace fuera de la aplicación.')
                entry = zipfile.ZipInfo(relative)
                entry.create_system = 3
                entry.external_attr = (stat.S_IFLNK | 0o777) << 16
                output.writestr(entry, target)
            elif path.is_file():
                output.write(path, relative)
    with zipfile.ZipFile(destination) as output:
        if output.testzip() is not None:
            raise ValueError('El IPA generado contiene un archivo dañado.')
        if 'Payload/Crimipedia.app/' + info['CFBundleExecutable'] not in output.namelist():
            raise ValueError('Falta el ejecutable dentro del IPA.')
    signed = (app / '_CodeSignature/CodeResources').is_file()
    report = {
        'version': info.get('CFBundleShortVersionString'),
        'build': info.get('CFBundleVersion'),
        'bundle': info.get('CFBundleIdentifier'),
        'platform': 'iphoneos',
        'architecture': 'arm64',
        'signed': signed,
        'requiresSideloadSigning': not signed,
        'records': len(records),
        'visibleSections': dict(collections.Counter(record.get('section') for record in records if not record.get('hidden'))),
        'bytes': destination.stat().st_size,
        'sha256': hashlib.sha256(destination.read_bytes()).hexdigest(),
        'commit': os.environ.get('GITHUB_SHA'),
    }
    (destination.parent / 'ipa-report.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('destination', type=Path)
    arguments = parser.parse_args()
    package(arguments.archive, arguments.destination)
