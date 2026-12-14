"""Prepare one complete, self-contained resource snapshot before Xcode."""
from pathlib import Path, PurePosixPath
import hashlib
import json
import os
import re
import shutil
import stat
import tempfile
import uuid
import zipfile

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / 'Resources'
ARCHIVE = ROOT / 'Archive'
STATE = ROOT / '.build' / 'resource-preparation.json'
LIMIT = 20 * 1024 * 1024
SHA = re.compile(r'[a-f0-9]{64}')


def sha256(path):
    value = hashlib.sha256()
    with path.open('rb') as source:
        for block in iter(lambda: source.read(1024 * 1024), b''):
            value.update(block)
    return value.hexdigest()


def resource_path(value):
    if not isinstance(value, str) or not value or '\\' in value or ':' in value:
        raise ValueError('Ruta de recurso no válida: ' + str(value))
    path = PurePosixPath(value)
    if path.is_absolute() or any(part in ('', '.', '..') for part in value.split('/')):
        raise ValueError('Ruta de recurso no permitida: ' + value)
    if path.parts[0] == 'Tiles':
        raise ValueError('Este proyecto usa MapKit y no admite el callejero antiguo.')
    return value


def snapshot_files(directory):
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError('Archive debe ser una carpeta local generada por el proyecto.')
    values = {}
    for path in directory.rglob('*'):
        if path.is_symlink():
            raise ValueError('Archive contiene enlaces simbólicos no permitidos.')
        if path.is_file():
            values[path.relative_to(directory).as_posix()] = {
                'sha256': sha256(path), 'bytes': path.stat().st_size
            }
    return values


def remove_owned_temporary(path):
    """Only remove a direct, explicitly generated temporary child of ROOT."""
    if path.parent.resolve() != ROOT.resolve() or not path.name.startswith(('.archive-staging-', '.archive-previous-')):
        raise ValueError('Se rechazó limpiar una ruta ajena al proyecto.')
    if path.is_symlink():
        raise ValueError('Se rechazó limpiar una carpeta enlazada.')
    if path.exists():
        shutil.rmtree(path)


def write_state(expected, manifest, manifest_sha):
    STATE.parent.mkdir(exist_ok=True)
    value = {'format': 'crimipedia-generated-archive', 'passed': True,
             'manifestSha256': manifest_sha, 'archive': 'Archive',
             'resourceFiles': len(expected), 'bytes': sum(x['bytes'] for x in expected.values()),
             'catalogSha256': expected['catalog.json']['sha256'],
             'catalogCounts': manifest['catalogCounts'], 'files': expected}
    temporary = STATE.with_name(STATE.name + '.' + uuid.uuid4().hex + '.tmp')
    try:
        temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2), encoding='utf-8')
        os.replace(temporary, STATE)
    finally:
        if temporary.exists():
            temporary.unlink()


def prepare():
    manifest_path = RESOURCES / 'manifest.json'
    manifest = json.loads(manifest_path.read_text(encoding='utf-8-sig'))
    if manifest.get('format') != 'crimipedia-resource-snapshot' or manifest.get('formatVersion') != 1:
        raise ValueError('El manifiesto de recursos no es válido.')
    files, packs = manifest.get('files'), manifest.get('packs')
    if not isinstance(files, list) or not files or len(files) > 10000 or not isinstance(packs, list) or not packs:
        raise ValueError('Faltan los archivos o paquetes de la instantánea completa.')
    expected, by_pack, pack_names = {}, {}, set()
    for item in packs:
        name = item.get('file')
        if not isinstance(name, str) or not re.fullmatch(r'resources-[0-9]{3}\.zip', name) or name in pack_names:
            raise ValueError('Nombre de paquete no válido o repetido.')
        if not isinstance(item.get('bytes'), int) or not 0 < item['bytes'] < LIMIT or not SHA.fullmatch(str(item.get('sha256', ''))):
            raise ValueError('Tamaño o huella de paquete no válido: ' + name)
        pack_names.add(name)
        by_pack[name] = {}
    for item in files:
        name = resource_path(item.get('path'))
        if name in expected or item.get('pack') not in pack_names:
            raise ValueError('Recurso repetido o sin paquete: ' + name)
        if not isinstance(item.get('bytes'), int) or not 0 <= item['bytes'] < LIMIT or not SHA.fullmatch(str(item.get('sha256', ''))):
            raise ValueError('Tamaño o huella de recurso no válido: ' + name)
        expected[name] = {'sha256': item['sha256'], 'bytes': item['bytes']}
        by_pack[item['pack']][name] = expected[name]
    if 'catalog.json' not in expected or sum(x['bytes'] for x in expected.values()) > 256 * 1024 * 1024:
        raise ValueError('El catálogo falta o la instantánea excede su tamaño permitido.')
    if len(expected) != manifest.get('resourceFiles') or expected['catalog.json']['sha256'] != manifest.get('catalogSha256'):
        raise ValueError('El catálogo y el manifiesto no coinciden.')

    # Verify all complete packs before writing any file. No network is used.
    for pack in packs:
        path = RESOURCES / pack['file']
        if not path.is_file() or path.stat().st_size != pack['bytes'] or sha256(path) != pack['sha256']:
            raise ValueError('Paquete incompleto o modificado: ' + pack['file'])
        with zipfile.ZipFile(path) as archive:
            infos = archive.infolist()
            names = [resource_path(info.filename) for info in infos]
            if len(names) != len(set(names)) or set(names) != set(by_pack[pack['file']]):
                raise ValueError('El paquete contiene una lista de recursos distinta: ' + pack['file'])
            for info in infos:
                mode = info.external_attr >> 16
                if info.is_dir() or stat.S_ISLNK(mode) or info.flag_bits & 1 or info.file_size != expected[info.filename]['bytes']:
                    raise ValueError('Entrada de recurso no válida: ' + info.filename)

    manifest_sha = sha256(manifest_path)
    previous = None
    if ARCHIVE.exists():
        current = snapshot_files(ARCHIVE)
        if current == expected:
            write_state(expected, manifest, manifest_sha)
            print('Archive listo: ' + str(len(expected)) + ' recursos completos; no se ha descargado contenido.')
            return
        if STATE.is_file():
            try:
                previous = json.loads(STATE.read_text(encoding='utf-8-sig'))
            except (OSError, ValueError):
                previous = None
        if not previous or previous.get('format') != 'crimipedia-generated-archive' or previous.get('archive') != 'Archive' or previous.get('files') != current:
            raise ValueError('Archive contiene archivos ajenos o modificados. Conserva esa carpeta y utiliza el proyecto limpio en una carpeta nueva.')

    staging = Path(tempfile.mkdtemp(prefix='.archive-staging-', dir=ROOT))
    old = None
    try:
        for pack in packs:
            with zipfile.ZipFile(RESOURCES / pack['file']) as archive:
                for info in archive.infolist():
                    target = staging / info.filename
                    target.parent.mkdir(parents=True, exist_ok=True)
                    value, written = hashlib.sha256(), 0
                    with archive.open(info) as source, target.open('wb') as output:
                        for block in iter(lambda: source.read(1024 * 1024), b''):
                            written += len(block)
                            if written > expected[info.filename]['bytes']:
                                raise ValueError('Recurso de tamaño inesperado: ' + info.filename)
                            value.update(block)
                            output.write(block)
                    if written != expected[info.filename]['bytes'] or value.hexdigest() != expected[info.filename]['sha256']:
                        raise ValueError('Recurso incompleto: ' + info.filename)
        catalog = json.loads((staging / 'catalog.json').read_text(encoding='utf-8-sig'))
        counts = {}
        for record in catalog['records']:
            if not record['hidden']:
                counts[record['section']] = counts.get(record['section'], 0) + 1
        if counts != manifest['catalogCounts']['visibleBySection'] or len(catalog['records']) != manifest['catalogCounts']['allRecords']:
            raise ValueError('El contenido del catálogo no coincide con esta instantánea.')
        if ARCHIVE.exists():
            old = ROOT / ('.archive-previous-' + uuid.uuid4().hex)
            ARCHIVE.rename(old)
        try:
            staging.rename(ARCHIVE)
        except BaseException:
            if old is not None and old.exists() and not ARCHIVE.exists():
                old.rename(ARCHIVE)
                old = None
            raise
        write_state(expected, manifest, manifest_sha)
        if old is not None:
            remove_owned_temporary(old)
        print('Archive preparado desde cero: ' + str(len(expected)) + ' recursos completos; no se ha descargado contenido.')
    finally:
        if staging.exists():
            remove_owned_temporary(staging)


if __name__ == '__main__':
    prepare()
