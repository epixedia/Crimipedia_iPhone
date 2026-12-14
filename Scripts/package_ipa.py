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
import subprocess
import tempfile
import zipfile

ARM64 = 0x0100000C

CATALOG_VALIDATION_MAIN = r'''import Foundation

struct CatalogValidationFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func codingPath(_ keys: [CodingKey]) -> String {
    keys.reduce("$") { path, key in
        if let index = key.intValue { return path + "[\(index)]" }
        return path + "." + key.stringValue
    }
}

func diagnostic(_ error: Error) -> String {
    switch error {
    case DecodingError.keyNotFound(let key, let context):
        return "Falta la clave \(codingPath(context.codingPath + [key])): \(context.debugDescription)"
    case DecodingError.valueNotFound(let type, let context):
        return "Valor nulo para \(type) en \(codingPath(context.codingPath)): \(context.debugDescription)"
    case DecodingError.typeMismatch(let type, let context):
        return "Tipo incorrecto para \(type) en \(codingPath(context.codingPath)): \(context.debugDescription)"
    case DecodingError.dataCorrupted(let context):
        return "Datos no válidos en \(codingPath(context.codingPath)): \(context.debugDescription)"
    default:
        return String(describing: error)
    }
}

func decodeEvent(_ value: [String: Any]) throws -> ArchiveEvent {
    let data = try JSONSerialization.data(withJSONObject: value)
    return try JSONDecoder().decode(ArchiveEvent.self, from: data)
}

func requireEventFailure(_ value: [String: Any], name: String,
                         accepts: (DecodingError) -> Bool) throws {
    do {
        _ = try decodeEvent(value)
        throw CatalogValidationFailure("Regresión \(name): se aceptó un evento no válido")
    } catch let error as DecodingError {
        guard accepts(error) else {
            throw CatalogValidationFailure("Regresión \(name): \(diagnostic(error))")
        }
    }
}

func validateEventDecoding() throws -> [String] {
    let base: [String: Any] = ["date": "2026/01/01", "title": "Evento de verificación",
                               "place": "Madrid", "kind": "Hechos"]
    guard try decodeEvent(base).note == "" else {
        throw CatalogValidationFailure("Regresión noteAbsent: una nota ausente debe quedar vacía")
    }
    var nullNote = base
    nullNote["note"] = NSNull()
    guard try decodeEvent(nullNote).note == "" else {
        throw CatalogValidationFailure("Regresión noteNull: una nota nula debe quedar vacía")
    }
    var textNote = base
    textNote["note"] = "Nota conservada"
    guard try decodeEvent(textNote).note == "Nota conservada" else {
        throw CatalogValidationFailure("Regresión noteText: se modificó una nota de texto")
    }
    var missingDate = textNote
    missingDate.removeValue(forKey: "date")
    try requireEventFailure(missingDate, name: "missingDateRejected") { error in
        if case .keyNotFound(let key, _) = error { return key.stringValue == "date" }
        return false
    }
    var numericNote = base
    numericNote["note"] = 42
    try requireEventFailure(numericNote, name: "numericNoteRejected") { error in
        if case .typeMismatch(_, let context) = error {
            return context.codingPath.last?.stringValue == "note"
        }
        return false
    }
    return ["noteAbsent", "noteNull", "noteText", "missingDateRejected", "numericNoteRejected"]
}

let catalogPath = CommandLine.arguments.count == 2 ? CommandLine.arguments[1] : "<sin catálogo>"
do {
    guard CommandLine.arguments.count == 2 else {
        throw CatalogValidationFailure("Uso: validate-catalog /ruta/Crimipedia.app/Archive/catalog.json")
    }
    let catalogURL = URL(fileURLWithPath: catalogPath)
    let payload = try JSONDecoder().decode(ArchivePayload.self, from: Data(contentsOf: catalogURL))
    guard !payload.records.isEmpty else { throw CatalogValidationFailure("$.records está vacío") }
    var identifiers = Set<String>()
    for (index, record) in payload.records.enumerated() {
        guard !record.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CatalogValidationFailure("ID vacío en $.records[\(index)].id")
        }
        guard identifiers.insert(record.id).inserted else {
            throw CatalogValidationFailure("ID repetido en $.records[\(index)].id: \(record.id)")
        }
    }
    let checks = try validateEventDecoding()
    let result: [String: Any] = ["passed": true, "records": payload.records.count,
                                 "events": payload.records.reduce(0) { $0 + $1.events.count },
                                 "regressionChecks": checks]
    let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
} catch {
    let message = "Validación Swift fallida en \(catalogPath): \(diagnostic(error))\n"
    FileHandle.standardError.write(Data(message.utf8))
    exit(1)
}
'''


def write_catalog_validation_sources(directory, source_root=None):
    """Write the CLI and real model prefixes; source_root is the Sources folder.

    This function only writes source files and can be inspected without Xcode.
    The application model is not replicated in the packaging script.
    """
    directory = Path(directory)
    source_root = Path(source_root) if source_root is not None else Path(__file__).resolve().parents[1] / 'Sources'
    directory.mkdir(parents=True, exist_ok=True)
    paths = []
    for name, marker in [('ArchiveModel.swift', '@MainActor final class ArchiveStore'),
                         ('ArchiveSearch.swift', 'extension ArchiveStore {')]:
        source = (source_root / name).read_text(encoding='utf-8-sig')
        if source.count(marker) != 1:
            raise ValueError('No se pudo aislar el modelo de producción: ' + str(source_root / name))
        prefix = source.partition(marker)[0]
        prefix = ''.join(line for line in prefix.splitlines(keepends=True)
                         if line.strip() not in {'import SwiftUI', 'import UIKit', 'import UniformTypeIdentifiers'})
        path = directory / name
        path.write_text(prefix, encoding='utf-8')
        paths.append(path)
    main = directory / 'main.swift'
    main.write_text(CATALOG_VALIDATION_MAIN, encoding='utf-8')
    return paths + [main]


def validate_catalog_with_swift(catalog_path):
    """Decode the archived catalog with the same Codable types used by the app."""
    catalog_path = Path(catalog_path).resolve()
    with tempfile.TemporaryDirectory(prefix='crimipedia-catalog-validation-') as temporary:
        directory = Path(temporary)
        sources = write_catalog_validation_sources(directory)
        executable = directory / 'validate-catalog'
        compile_command = ['xcrun', 'swiftc', '-swift-version', '5', *map(str, sources), '-o', str(executable)]
        try:
            compiled = subprocess.run(compile_command, capture_output=True, text=True, check=True)
            if compiled.stdout.strip():
                print(compiled.stdout.strip())
            if compiled.stderr.strip():
                print(compiled.stderr.strip())
            completed = subprocess.run([str(executable), str(catalog_path)], capture_output=True, text=True, check=True)
        except FileNotFoundError as error:
            raise ValueError('Se necesita xcrun swiftc de Xcode para validar el catálogo de producción.') from error
        except subprocess.CalledProcessError as error:
            details = '\n'.join(value.strip() for value in (error.stdout, error.stderr) if value and value.strip())
            raise ValueError('No ha pasado la validación Swift del catálogo ' + str(catalog_path) + '\n' + details) from error
        result = json.loads(completed.stdout)
    if result.get('passed') is not True:
        raise ValueError('La validación Swift no confirmó el catálogo: ' + str(catalog_path))
    result['method'] = 'Foundation JSONDecoder with production ArchivePayload'
    result['catalogSha256'] = hashlib.sha256(catalog_path.read_bytes()).hexdigest()
    print('Catálogo archivado validado con los modelos Swift de producción: ' + json.dumps(result, ensure_ascii=False))
    return result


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
    catalog_validation = validate_catalog_with_swift(catalog_path)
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
        'catalogValidation': catalog_validation,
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
